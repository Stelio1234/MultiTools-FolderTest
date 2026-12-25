# Folder Test

A small iPhone app that checks one thing: can a MultiTools app add instances and mods to Amethyst's folder?

Needs iOS 17 or later, and Amethyst installed and opened at least once.

## Build it

1. Make a new GitHub repository and upload everything in this folder, including the hidden `.github` folder.
2. Open the **Actions** tab and wait for **Build IPA** to finish.
3. Open the finished run and download **FolderTest** under Artifacts. Unzip it to get `FolderTest.ipa`.
4. Install the IPA the same way you installed Amethyst.

If you upload from a phone or the browser and `.github` doesn't come along, choose **Add file > Create new file**, name it `.github/workflows/build.yml`, and paste in that file's contents.

## Run the test

1. Swipe Amethyst closed.
2. Tap **Pick the Amethyst folder**, then choose **On My iPhone > Amethyst**.
3. Tap **Add the test instance**.
4. Tap **Open Amethyst** and check whether **Folder Test** is there and already selected.
5. Press Play and see if Minecraft 1.21.1 starts with Fabric.
6. Close both apps and reopen Folder Test. It should say it remembered the folder.

Swipe Amethyst closed again, then tap **Remove the test instance** to clean up.

## What it changes

In the Amethyst game folder you pick, it adds:

- a profile named `Folder Test` in `launcher_profiles.json`, after saving a backup beside it
- `custom_gamedir/multitools-folder-test`, holding Fabric API
- the Fabric loader file in `versions`, if you don't have it

It doesn't edit your other instances.
