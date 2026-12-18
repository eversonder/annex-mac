# Annex for Mac

Your [Annex](https://annex.eversonder.com) sandboxes in the macOS menu bar: what runs where and what it costs, CPU, memory and disk for each, your workspace's usage, and a shell, a port in the browser, pause, resume or stop in one click.

It runs the [annex command](https://github.com/eversonder/annex-cli), bundled inside, for everything, so the app and `annex` in a terminal share one sign-in. Settings can install that command for your terminal too.

macOS 13 or later, Apple silicon or Intel.

## Install

Download `Annex.dmg` from the latest release, open it and drag Annex into Applications. Until the app is signed by Apple, macOS blocks it the first time: open System Settings → Privacy & Security and click Open Anyway.

## Build

```sh
./build.sh          # dist/Annex.app and dist/Annex.dmg; needs Xcode's command line tools and Go
```

`CLI_VERSION` picks the annex-cli tag to bundle (default in `build.sh`). With `DEVELOPER_ID` and `NOTARY_PROFILE` set, it signs and notarizes the app.

`ANNEX_PREVIEW=demo swift run` shows the menu in a window with made-up sandboxes, for working on its look.
