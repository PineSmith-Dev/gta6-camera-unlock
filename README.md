# Camera Unlock (GTA VI, VISE)

Some gameplay moments, like pumping gas or showering, keep the normal camera but limit how far you can turn it. This mod lets you lift those limits so the camera turns a full 360° and looks up and down like it does in free roam.

- No freecam. It's the game's own camera with its borders removed.
- **Click L3** to unlock, click again to lock. A hint shows bottom left when a scene limits the camera.
- Gameplay only. Nothing happens in cutscenes, and an unlock is dropped as soon as one starts.
- The phone and getting into vehicles also limit the camera, so those never bring up the hint.
- With the camera unlocked, looking up stops before it clips through things overhead (like the shower head).

## Requirements
- GTA VI **1.0.2.1** running through VODKA
- [VISE](https://github.com/letilav0/vise) 0.9.1 or newer (the mod uses its Luau runtime and the bundled `ui_kit` library)

On a different game build the plugin checks the code it hooks first, logs `could not hook the camera settings (wrong game build?)` and does nothing.

## Install
Copy the two files into your VODKA folder (usually `%LOCALAPPDATA%\VODKA`):

| From this repo | To |
|---|---|
| `scripts/camera_unlock.luau` | `VODKA\scripts\` |
| `plugins/camera_unlock_hook.asi` | `VODKA\plugins\` |

`mods.json` lists the same mapping. To uninstall, delete the two files.

## How it works
The plugin hooks the camera's settings-override applier. When a scene pushes heading limits onto the camera, it tells the script (`camera_unlock:limits`). While unlocked, it widens the heading limits to the whole circle and puts the free-roam pitch range back. The script handles L3, the hint and the cutscene check.

## Build the plugin yourself
`src/` has the plugin source. With VS 2022 Build Tools installed, set `VISE_SDK` to the `sdk` folder of a VISE checkout and run `src\build.bat`.

## Credits
Made by PineSmith-Dev. Built on [VISE](https://github.com/letilav0/vise).

## Legal notice
This is an unofficial, fan-made project. It is not affiliated with, endorsed by, or sponsored by Rockstar Games, Take-Two Interactive, or any of their subsidiaries.

- *Grand Theft Auto*, *GTA VI*, Rockstar Games and Take-Two Interactive are trademarks of their respective owners. All other trademarks belong to their owners.
- This repository contains no game assets, game code, or copyrighted material from the game. You need your own legitimate copy of the game.
- Intended for single-player use only. Don't use it in online or multiplayer modes.
- Modifying game software may break the game's terms of service or end-user license agreement. Check them yourself before installing, and use this mod at your own risk.
- This mod is provided as is, with no warranty. The author is not responsible for crashes, corrupted saves, account actions or any other damage that results from using it. Back up your saves first.
- This mod depends on [VISE](https://github.com/letilav0/vise), which has its own license and terms.

## License
MIT, see [LICENSE](LICENSE). The license covers this mod's own code only, not the game or VISE.
