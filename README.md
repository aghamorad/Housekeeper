# Housekeeper

<p align="center">
  <img src="docs/images/housekeeper-banner.jpg" width="860" alt="Housekeeper. It started as a disk cleaner. A red pixel-art octopus in a rubbish bin holding a floppy disk. Free and open source for macOS." />
</p>

[**Download Housekeeper for macOS**](https://github.com/aghamorad/Housekeeper/releases/latest) · [All releases](https://github.com/aghamorad/Housekeeper/releases) · [What's changed](CHANGELOG.md) · [MIT licence](LICENSE)

It started as a disk cleaner.

I made Housekeeper largely out of frustration with my own Mac. Between Claude projects, local AI models, Python environments and the assorted detritus left behind by applications I'd long since forgotten about, I found myself losing tens of gigabytes without having the slightest idea what half of it was. Most disk cleaners seemed perfectly capable of telling me how much space a folder occupied, but considerably less capable of telling me what the bloody thing was for.

What I wanted was a way of working out which of these things I still needed, which I could get rid of, and which I should very much leave alone. I also wanted to learn something in the process, rather than just watch an impressively large number of gigabytes disappear at the press of a button.

Somewhere along the way, I started adding all the other little utilities I was forever opening on my Mac. It now does considerably more than I had intended it to, though the original principle remains much the same: show me what is going on, explain it in terms I can understand, and let me decide what to do about it.

The little octopus is the housekeeper.

## What it actually does

| Tool | What you can do with it |
| --- | --- |
| **Safe Clean Up & Uninstaller** | Find large caches, logs, abandoned support files and application leftovers; inspect their exact paths and decide what to remove. |
| **Space Lens** | See where your disk space has gone, including the directories the Finder does not normally show you. |
| **App Updates & Check My Setup** | See where applications and command-line tools came from, check for updates, and spot broken links or overlapping installations. |
| **AI Workstation & Local Models** | See which assistants, runtimes and background services are running, inspect their wiring, and load or unload supported local models. |
| **Background Activity, Drive & Battery Health** | See what is consuming CPU and memory and inspect the reported health of connected drives and the battery. |
| **Route Sweep & Network Tools** | Compare supported VPN routes and available endpoints, inspect network conditions, test speed, and manage DNS and VPN tunnels with the appropriate controls. |
| **Two Folders** | Compare a library with its backup, identify differences and copy selected missing files without treating an absent drive as an empty library. |
| **MediaDock, Bookbind & Bookkeeping** | Manage supported media downloads, make audiobooks from audio files, and organize browser bookmarks. |

If all you want to do is clean up your Mac, stay in Simple mode. The more elaborate stuff is there when you need it. Your most-used apps can appear on the Simple homepage, and the menu-bar octopus gives you a quick view of what the Mac is doing without having to open the full window.

## A word about cleaning things

A folder taking up twenty gigabytes isn't necessarily twenty gigabytes of rubbish. It might be a model you would have to spend a day downloading again, a project you haven't backed up, or something another application depends upon.

Housekeeper audits known locations and reports what it can establish from the evidence it finds. If it cannot classify something confidently, or cannot read it because of permissions, it should say so. It does not purport to understand every file on your machine.

- Nothing in the cleanup results is selected for you. Review the proposed actions before running them.
- The ordinary cleanup mode moves eligible items to the macOS Trash. If you prefer Housekeeper to keep its own reversible record and recovery location, enable Quarantine Mode in Settings.
- Personal documents, conversation histories, credentials and protected model libraries are not ordinary disposable caches. **Leave It Alone** lets you protect additional paths.
- The setup check and repair tools are distinct from a disk scan. They can make changes when you ask them to, so read the explanation and proposed action. In AI Workstation, supported configuration repairs show a preview and save a backup.
- Restore cannot safely overwrite a new file that has since appeared at the old path. A missing or unmounted backup drive is not treated as a blank drive.

The idea is to make the thing useful without asking you to confer some sort of blind faith upon an animated octopus.

## The housekeeper (the octopus itself)

Open the chat with **⌘K** or from the menu bar. Ask about a folder in front of you, or ask a question about your Mac in ordinary language. Chat is optional; choose a supported downloadable local model or, on a compatible Mac, Apple's on-device Foundation Model.

The Apple model can also perform a limited set of named actions, such as opening a Housekeeper screen, checking memory and loading or unloading a supported local model. It's not an unrestricted shell agent, and a generated answer isn't a substitute for Housekeeper's recorded cleanup assessment.

The disk scan and local chat do not need a cloud AI service. Some other utilities necessarily use the internet: checking and downloading updates, downloading models or requested media, looking up book metadata, and testing network endpoints, for example.

## Design

I have a soft spot for old Mac utilities. They tended to look as though somebody had actually sat down and thought about what you were trying to do. The pixel-art octopus is a small nod to that world, rather than an attempt to recreate an old operating system wholesale.

Housekeeper itself is a native SwiftUI/AppKit application, with a burgundy Liquid Glass interface, System/Light/Dark appearance choices, and a customizable menu bar. You can hide the Dock icon, adjust text size and turn off animation using the system's Reduce Motion setting.

## Installing

Housekeeper is free to download. The [latest published release](https://github.com/aghamorad/Housekeeper/releases/latest) contains a universal package for Apple silicon and Intel Macs. Check the release-specific supported macOS versions. The prospective full-desktop source candidate is held, not a new public binary: the new source and main compiler target require macOS 13.3 because actual llama BLAS references a 13.3 API. The candidate still needs a new package and actual minimum-OS verification; macOS 13.3 behavior is not yet certified. See [source closure](docs/full-desktop-source-closure.md). Some features, including Apple Intelligence chat and native Liquid Glass, require newer systems and compatible hardware.

1. Download `Housekeeper-macOS-universal.zip` from the release page.
2. Extract the ZIP and move the app to Applications.
3. Open it. Releases are ad-hoc signed, not Apple-notarized, so macOS may display a warning. Only open a copy obtained from this repository if you trust it.
4. Grant Full Disk Access only if you want Housekeeper to inspect locations macOS otherwise protects. It reports permission-limited results rather than treating inaccessible locations as empty.

The release's `SHA256SUMS.txt` lets you verify the download before opening it. In Terminal, run `shasum -a 256 Housekeeper-macOS-universal.zip` in the download's directory and compare the hash with the published one.

## Building and inspecting the source

The Xcode project is [Housekeeping.xcodeproj](Housekeeping.xcodeproj). Open it in Xcode, choose the Housekeeping target and build. Accept the Xcode license and select a local signing team if prompted.

The project also provides these checks:

```bash
./script/typecheck.sh
./script/test_safety.sh
./script/build_and_run.sh --verify
```

The prospective full-desktop runtime transition deliberately holds the historical packaging and runtime restoration commands. Use only a reviewed fresh-runtime build recipe, exact dependency lock and completed verification gates before producing any distributable package; see [Runtime/README.md](Runtime/README.md) and [runtime provenance](docs/full-desktop-runtime-provenance.md).

The application rules are in [Housekeeping/Resources/Rules](Housekeeping/Resources/Rules). The implementation is in [Housekeeping/Sources](Housekeeping/Sources), and regression coverage is in [HousekeepingTests](HousekeepingTests). Keep the [changelog](CHANGELOG.md) handy for version-specific features and changes.

Older technical explanations of the original scanner, protection rules, setup check and folder comparison are preserved in the [previous README](https://github.com/aghamorad/Housekeeper/blob/92ac4ef57734e1607a4751205f4501acf67b485d/README.md); refer to the current source and changelog for behavior that has since changed.

If you come across something that doesn't work, [open an issue](https://github.com/aghamorad/Housekeeper/issues). A description of what you were doing, which version of the app you're using and what happened is considerably more useful than a screenshot of the octopus, lovely though he is.

## Licence

Housekeeper's original code and documentation are available under the [MIT License](LICENSE). You are free to use and adapt the code, including commercially, while retaining its copyright and licence notice. The mascot and project identity are separate, and bundled third-party components keep their own terms. See [Licensing and third-party components](LICENSING.md) for details.
