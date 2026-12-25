# ModDock

An iPhone app by [MultiTools](https://themultitools.xyz) that builds Minecraft: Java Edition instances and opens them in [Amethyst](https://github.com/AngelAuraMC/Amethyst-iOS).

- Browse and install mods and modpacks from Modrinth
- Adds the other mods a mod needs, and warns about clashes
- Updates mods, and can undo an update
- Opens and shares `.mrpack` modpack files

Needs iOS 17 or later. Fabric, Quilt and plain Minecraft are supported. Forge and CurseForge aren't yet.

## Install

1. Open the latest finished run under **Actions** and download **ModDock** from Artifacts.
2. Unzip it and install `ModDock.ipa` with SideStore or AltStore. In other signing apps, turn on "use profile's bundle ID", or iOS won't let ModDock open Amethyst's folder.
3. In ModDock's settings, pick **On My iPhone > Amethyst**.

## What it changes in Amethyst

Each instance gets a folder in `custom_gamedir` and a profile in `launcher_profiles.json`. The first time, the original profile file is saved as `launcher_profiles.before-moddock.json`. Your other profiles, worlds and settings aren't changed.

Not made by or connected to Mojang, Microsoft, Modrinth, CurseForge or Amethyst.
