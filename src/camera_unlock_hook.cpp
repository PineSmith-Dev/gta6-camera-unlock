// Camera Unlock hook (VISE C ABI 1.6, GTA VI 1.0.2.1)
//
// Activity cameras (refuelling, showering ...) limit how far the gameplay
// camera can turn. Found by reverse engineering (2026-12-20):
//
// - Camera settings use an override stack: a default, plus overrides scenes push.
//   0x140300670 applies one vec4 setting each frame:
//     *(param+0x18) = count(param+0x34) ? top override (+0x30) : default *(param+0x10)
// - The heading limits are one such setting: param at orient+0x700 writes
//   (min, max, ..) to orient+0x1C10; the clamp at 0x1408F3A90 (and other
//   camera code) read them there. The pitch limits sit at orient+0x1C20 (read
//   by the pitch clamp 0x1408F3A30 and the pitch input limit 0x1408F3E50).
//
// While camera_unlock.luau says "unlocked", the detour lets the game apply the
// setting, then widens the heading limits to the full circle and puts the
// pitch limits back to the camera's default (free roam) values. It also
// reports whether a scene has pushed a limit override (the hint shows then).
//
// The detour runs on game threads outside VISE's fault guard: it touches only
// its argument's memory and atomics. Events happen in the tick callback.

#include <vise.hpp>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdint>
#include <cstring>

namespace {

constexpr uint64_t kApplyVec4Rva = 0x00300670u;
constexpr uint8_t kApplyVec4Start[] = {0x8B, 0x41, 0x34, 0x85, 0xC0, 0x74, 0x28, 0x48, 0x8B, 0x51, 0x38};
constexpr uint64_t kHeadingLimitsFromParam = 0x1510; // orient+0x1C10 - (orient+0x700)
constexpr uint64_t kOrientFromHeadingParam = 0x700;
constexpr uint64_t kPitchLimitsInOrient = 0x1C20;
constexpr float kNoLimit = 3.2f;                     // a bit past pi: the whole circle
constexpr double kOverrideGoneSeconds = 0.5;
constexpr uint64_t kPitchInOrient = 0x1C34;          // the camera's up/down angle (angles at orient+0x1C30)
constexpr float kNone = 1e9f;

using ApplyFn = void(void* param);

struct State {
    vise::Host host{nullptr};
    vise_handle_t hook{}, tick{}, sub{}, sub_colliding{};
    ApplyFn* original = nullptr;
    std::atomic<bool> unlocked{false};
    std::atomic<uint32_t> overridden{0};       // frames a scene override was seen on the heading limits
    std::atomic<uintptr_t> orient{0};    // camera orient object, learned from the heading param
    std::atomic<bool> pitch_seen{false};
    bool told_pitch = false;
    // Collision stop: camera_unlock.luau says when collision pushes the camera into the head.
    // The last up/down angle without that becomes the limit on the side the camera was moving to.
    std::atomic<bool> colliding{false};
    std::atomic<float> last_good{kNone}, stop_lo{-kNone}, stop_hi{kNone};
    std::atomic<uint32_t> stops_learned{0};
    bool told_on = false;
    double since_override = 1e9;
    double since_told = 0.0;
};

State g;

void on_apply_vec4(void* param)
{
    g.original(param);
    const auto p = reinterpret_cast<uintptr_t>(param);
    const auto dest = *reinterpret_cast<float* const*>(p + 0x18);
    const auto d = reinterpret_cast<uintptr_t>(dest);
    const bool heading = d == p + kHeadingLimitsFromParam;
    const uintptr_t orient = g.orient.load(std::memory_order_relaxed);
    const bool pitch = !heading && orient != 0 && d == orient + kPitchLimitsInOrient;
    if (!heading && !pitch)
        return; // some other setting
    if (heading)
        g.orient.store(p - kOrientFromHeadingParam, std::memory_order_relaxed);
    else
        g.pitch_seen.store(true, std::memory_order_relaxed);
    if (heading && *reinterpret_cast<const uint32_t*>(p + 0x34) != 0u) // pitch is overridden in normal play too
        g.overridden.fetch_add(1u, std::memory_order_relaxed);
    if (!g.unlocked.load(std::memory_order_relaxed))
        return;
    if (heading) {
        dest[0] = -kNoLimit;
        dest[1] = kNoLimit;
    } else {
        // the camera's own default: the free-roam up/down range
        const auto deflt = *reinterpret_cast<const float* const*>(p + 0x10);
        std::memcpy(dest, deflt, 4 * sizeof(float));
        const float angle = *reinterpret_cast<const float*>(orient + kPitchInOrient);
        const float good = g.last_good.load(std::memory_order_relaxed);
        if (!g.colliding.load(std::memory_order_relaxed)) {
            g.last_good.store(angle, std::memory_order_relaxed);
        } else if (good != kNone) {
            // Only the camera-high side (negative angle: shower head, ceiling). Going low the camera
            // just slides along the floor as in the base game (no floor stop: by design).
            if (angle < good && good < 0.0f && g.stop_lo.load(std::memory_order_relaxed) == -kNone) {
                g.stop_lo.store(good, std::memory_order_relaxed);
                g.stops_learned.fetch_add(1u, std::memory_order_relaxed);
            }
        }
        dest[0] = std::max(dest[0], g.stop_lo.load(std::memory_order_relaxed));
        dest[1] = std::min(dest[1], g.stop_hi.load(std::memory_order_relaxed));
    }
}

void VISE_CALL on_unlock_event(void*, vise_str_view_t, vise_str_view_t payload)
{
    g.unlocked.store(payload.len == 4 && std::memcmp(payload.data, "true", 4) == 0, std::memory_order_relaxed);
    // every unlock starts with no collision stops
    g.colliding.store(false, std::memory_order_relaxed);
    g.last_good.store(kNone, std::memory_order_relaxed);
    g.stop_lo.store(-kNone, std::memory_order_relaxed);
    g.stop_hi.store(kNone, std::memory_order_relaxed);
}

void VISE_CALL on_colliding_event(void*, vise_str_view_t, vise_str_view_t payload)
{
    g.colliding.store(payload.len == 4 && std::memcmp(payload.data, "true", 4) == 0, std::memory_order_relaxed);
}

void VISE_CALL on_tick(void*, double dt)
{
    if (g.overridden.exchange(0u, std::memory_order_relaxed) != 0u)
        g.since_override = 0.0;
    else
        g.since_override += dt;
    if (!g.told_pitch && g.pitch_seen.load(std::memory_order_relaxed)) {
        g.told_pitch = true;
        g.host.log(VISE_LOG_INFO, "camera_unlock_hook: found the pitch limit setting");
    }
    if (const auto n = g.stops_learned.exchange(0u, std::memory_order_relaxed); n != 0u) {
        char line[128];
        std::snprintf(line, sizeof line, "camera_unlock_hook: collision stop set (up/down %.3f..%.3f)",
            static_cast<double>(g.stop_lo.load()), static_cast<double>(g.stop_hi.load()));
        g.host.log(VISE_LOG_INFO, line);
    }
    const bool on = g.since_override < kOverrideGoneSeconds;
    g.since_told += dt;
    if (on != g.told_on) {
        g.told_on = on;
        g.host.log(VISE_LOG_INFO, on ? "camera_unlock_hook: scene camera limits on" : "camera_unlock_hook: scene camera limits off");
    } else if (g.since_told < 1.0) {
        return;
    }
    // also repeated every second, so a reloaded script picks the state up
    g.since_told = 0.0;
    g.host.emit_event("camera_unlock:limits", on ? "true" : "false");
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1* host, vise_plugin_info_v1* info)
{
    const vise::Host api(host);
    if (const auto st = api.check(); st != VISE_OK)
        return st;
    if (g.host)
        return VISE_ERR_ALREADY_REGISTERED;
    if (const auto st = vise::fill_info(info, "camera_unlock_hook", "1.5.1", "PineSmith-Dev"); st != VISE_OK)
        return st;
    g.host = api;
    if (!api.has_hooks() || !api.has_events()) {
        api.log(VISE_LOG_INFO, "camera_unlock_hook: host has no hooks or events; nothing to do");
        return VISE_OK;
    }
    if (const auto st = api.register_hook(kApplyVec4Rva, &on_apply_vec4, &g.original, &g.hook, kApplyVec4Start);
        st != VISE_OK) {
        api.log(VISE_LOG_WARN, "camera_unlock_hook: could not hook the camera settings (wrong game build?)");
        return VISE_OK;
    }
    api.subscribe_event("camera_unlock:unlocked", &on_unlock_event, nullptr, &g.sub);
    api.subscribe_event("camera_unlock:colliding", &on_colliding_event, nullptr, &g.sub_colliding);
    api.register_tick(&on_tick, nullptr, &g.tick);
    api.log(VISE_LOG_INFO, "camera_unlock_hook: hooked the camera limit settings");
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1*)
{
    // VISE removes the hook, tick and subscription; a detour still running must pass through.
    g.unlocked.store(false, std::memory_order_relaxed);
}
