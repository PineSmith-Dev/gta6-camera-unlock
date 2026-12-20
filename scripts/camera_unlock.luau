--!strict
-- Camera Unlock v6 (GTA VI 1.0.2.1, VISE)
--
-- Some gameplay moments (pumping gas, showering ...) keep the normal camera
-- but push turning limits onto its settings. When a scene does, a hint shows
-- on the left: click L3 to unlock the camera (full 360 and free-roam up/down),
-- click L3 again to lock it. Never during cutscenes: nothing shows and an
-- unlock is dropped as soon as one plays.
--
-- Needs plugins/camera_unlock_hook.asi: it widens the camera's limit settings
-- while unlocked, and tells this script when a scene pushes limits on or off.
--
-- Hot reload: save this file and VISE swaps it in, no restart.

local UI = require("ui_kit")

-- Settings ---------------------------------------------------------------------

local DEBUG = false -- the live readout in the top left (turn off once it works)
local HINT_ICON = "btn_ls" -- the game's left-stick-click icon (R3 flips the camera)
local HINT_X = 0.02 -- the hint's left edge, as a share of the screen width
local HINT_Y = 991 / 1080 -- its top, as a share of the screen height (the game's own prompt row)
local HINT_SECONDS_FOUND = 4.0
local HINT_SECONDS_TOGGLE = 2.5
local PULL_IN = 0.9 -- camera nearer than this share of its free distance = collision (shower head, floor, wall); up/down stops there
local HEAD_HEIGHT = 0.65 -- the head, above the player's position
local MIN_SCENE_SECONDS = 2.0 -- limits must stay on this long before the hint shows (skips brief ones, e.g. getting off a bike)

-- L3 as the game reports it (logged in the shower and at the pump; INPUT_DUCK never fires there)
local L3_NAMES = { "INPUT_SCRIPT_LS", "INPUT_FRONTEND_LS" }
local L3_HASHES = {}
for i, name in ipairs(L3_NAMES) do
    L3_HASHES[i] = vise.joaat(name)
end

-- State --------------------------------------------------------------------------

local limits_on = false -- the scene has limits switched on (told by the hook plugin)
local unlocked = false
local hint_left = 0.0
local colliding = false
local free_distance = 0.0 -- the farthest the camera has been from the head this unlock
local raw_limits = false -- what the plugin last said
local raw_for = 0.0 -- how long it has said "on"
local last_event = "loaded (waiting for a scene)"
local l3_was_down, l3_down = false, false
local gameplay_on = false
local phone_on = false
local vehicle_on = false
local hint_w = 260.0 -- the hint's width, measured each time it draws
local pending_limits: boolean? = nil -- from the event, handled on the next tick

local function call(name: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, name, sig, ...)
end

local function note(text: string)
    last_event = text
    vise.log("camera_unlock: " .. text)
end

-- How far the rendered camera is from the player's head (nil if unknown).
local function camera_to_head(): number?
    local ok, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or not vise.native.handle_valid(ped) then
        return nil
    end
    local ok_p, px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    local ok_c, cx, cy, cz = call("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    if not ok_p or not ok_c then
        return nil
    end
    local dx, dy, dz = cx - px, cy - py, cz - (pz + HEAD_HEIGHT)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- The phone and vehicles (getting in, or sitting still before the engine starts) push the
-- same heading limits as a scene does, so they must not start one. Returns phone, vehicle.
local function not_a_scene(): (boolean, boolean)
    local ok, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or not vise.native.handle_valid(ped) then
        return false, false
    end
    local ok_m, phone = call("MOBILE::_IS_PED_MOBILE_PHONE_ACTIVE", "h->b", ped)
    local ok_v, vehicle = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, true, false, false) -- true: getting in counts
    return ok_m and phone == true, ok_v and vehicle == true
end

local function set_colliding(on: boolean)
    if colliding ~= on then
        colliding = on
        vise.events.emit("camera_unlock:colliding", on)
    end
end

local function set_unlocked(on: boolean, why: string)
    if unlocked == on then
        return
    end
    unlocked = on
    colliding, free_distance = false, 0 -- the plugin resets its collision stops on every toggle
    vise.events.emit("camera_unlock:unlocked", on)
    note(why)
end

-- L3, read through the game's own controls (works with any pad the game reads).
-- L3 also means crouch to the game; it can't be blocked (no disable natives in 1.0.2.1), but scenes lock crouch anyway.
local function l3_pressed(): boolean
    l3_down = false
    for i, h in ipairs(L3_HASHES) do
        call("PAD::ENABLE_CONTROL_ACTION", "i32,u32,b->", 0, h, true)
        local ok, down = call("PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, h)
        if ok and down == true then
            l3_down = true
        end
    end
    local pressed = l3_down and not l3_was_down
    l3_was_down = l3_down
    return pressed
end

vise.events.on("camera_unlock:limits", function(on: any)
    pending_limits = on == true
end)

-- The hint and the debug readout --------------------------------------------------

UI.hud(function(dt: number)
    if DEBUG then
        local lines = {
            string.format("CAMERA UNLOCK   scene limits %s   %s   gameplay cam %s",
                if limits_on then "ON" else "off", if unlocked then "UNLOCKED" else "locked", tostring(gameplay_on)),
            "L3 " .. tostring(l3_down) .. "   phone " .. tostring(phone_on) .. "   vehicle " .. tostring(vehicle_on) .. "   last: " .. last_event,
        }
        for i, line in ipairs(lines) do
            UI.text(line, 40, 40 + (i - 1) * 30, { face = "bold" })
        end
    end
    if hint_left <= 0 or not limits_on or not gameplay_on then
        return
    end
    hint_left -= dt
    -- UI.hints lines up from a right edge and returns its left edge: put the left edge at HINT_X.
    local left = UI.width() * HINT_X
    local used = UI.hints({ { HINT_ICON, if unlocked then "Lock Camera" else "Unlock Camera" } },
        left + hint_w, UI.height() * HINT_Y)
    hint_w = math.max(1, left + hint_w - used - 17 * UI.height() / 1080) -- 17 = the trailing pair gap
end)

-- Tick ----------------------------------------------------------------------------

if not vise.native.available() then
    vise.log("camera_unlock: natives unavailable on this host; staying idle")
    return
end

vise.on_unload(function(_reason: string)
    vise.events.emit("camera_unlock:unlocked", false) -- never leave the hook swallowing
end)

vise.on_tick(function(dt: number)
    local ok_g, on = call("CAMERA::IS_GAMEPLAY_CAM_RENDERING", "->b")
    local ok_c, cut = call("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
    gameplay_on = ok_g and on == true and not (ok_c and cut == true)
    if unlocked and not gameplay_on then
        set_unlocked(false, "cutscene or other camera, locked again")
    end
    -- L3 only matters in a scene; outside one, treat it as held so a press carried in doesn't count
    local pressed = false
    if limits_on then
        pressed = l3_pressed()
    else
        l3_was_down, l3_down = true, false
    end

    if pending_limits ~= nil then
        raw_limits, pending_limits = pending_limits, nil
    end
    -- only asked while a scene could be starting, to keep the natives per tick down
    if raw_limits and not limits_on then
        phone_on, vehicle_on = not_a_scene()
    else
        phone_on, vehicle_on = false, false
    end
    raw_for = if raw_limits and not phone_on and not vehicle_on then raw_for + dt else 0
    -- the phone or a vehicle can't start a scene, but taking the phone out during one doesn't end it
    local p = raw_limits and (limits_on or raw_for >= MIN_SCENE_SECONDS)
    if p ~= limits_on then
        if p then
            limits_on = true
            hint_left = HINT_SECONDS_FOUND
            note("scene switched camera limits on")
        else
            limits_on, hint_left = false, 0
            set_unlocked(false, "scene over, camera back to normal")
            note("scene switched camera limits off")
        end
    end

    if limits_on then
        if pressed and gameplay_on then
            set_unlocked(not unlocked, if unlocked then "locked again" else "unlocked")
            hint_left = HINT_SECONDS_TOGGLE
        end
    end
    if unlocked then
        local d = camera_to_head()
        if d ~= nil then
            free_distance = math.max(free_distance, d)
            set_colliding(d < free_distance * PULL_IN)
        end
    end
    UI.tick(dt)
end)

vise.log("camera_unlock v6 loaded (needs plugins/camera_unlock_hook.asi)")
