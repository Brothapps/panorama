<p align="center"><img src="assets/icon.png" width="160" alt="Panorama"></p>
<h1 align="center">Panorama</h1>
<p align="center">Your disk as a world you can fly over,<br>and everything you need to keep your Mac clean.</p>
<p align="center"><b>The equivalent of CleanMyMac, but free, forever.</b></p>
<p align="center"><a href="README.ca.md">Català</a></p>

<p align="center"><a href="https://buy.stripe.com/eVq28qdPi7Mh9o56DX24000"><img src="assets/coffee.svg" width="236" alt="Buy us a coffee"></a></p>

<p align="center"><img src="assets/flight.png" width="900" alt="A swan flying over folders drawn as bubbles"></p>

A native, open-source Mac app. It follows the language of your Mac: Catalan, Spanish, English, French, German or Japanese, and English for the rest. You can pick another one in the app's Language menu. The pictures come from test folders.

## What it does

<p align="center"><img src="assets/map.png" width="760" alt="Disk map, with bigger folders as bigger, redder spheres"></p>

- **Disk map.** Every file is a sphere: the more space it takes, the bigger and redder it is. Panorama tells you which project or app it belongs to. Drag to turn the map into a ball you can spin; Shift-drag or the right button moves it.
- **Flight.** Fly over it as a swan and enter any bubble. Inside a folder, its files float around you; inside a file, there is a galaxy made of its bytes, with a preview.
- **Clean-up.** Caches, logs, Xcode, developer junk and AI models, trash cans, Mail attachments, installers, app leftovers, languages, Intel code and iPhone backups.
- **Files.** Duplicates compared byte by byte, similar photos, large and forgotten files, downloads and local copies of cloud files.
- **Ask AI.** Tick some files and ask what they are and whether you can delete them. Claude or Codex answers with the account you already have on your Mac; you can also choose Gemini, or Ollama, which runs on the Mac itself. It only gives advice: it cannot open or delete anything.
- **Apps.** Uninstall them with everything they left behind, and look for updates.
- **Startup items, privacy, browser tabs, mail, maintenance and the state of your Mac.**

It does not include an antivirus.

<p align="center"><img src="assets/inside.png" width="760" alt="Inside a folder, its files float around the swan"></p>

<p align="center"><img src="assets/clean.png" width="760" alt="Clean-up, with each kind of junk as a sphere"></p>

## How it deletes things

- Nothing goes without your click. Anything doubtful is left unselected.
- Caches wait one minute before being deleted, and you can undo it. Your own files go to the Trash.
- One of each group of duplicates or similar photos is always kept.
- It only deletes directly in known places. It never touches keys, passwords, messages or photo libraries.
- The space shown is what you really get back, without counting shared data.
- When a password is needed, macOS asks for it; Panorama never sees it.

The clean-up has been tested on test folders. Cleaning real files, tasks that need a password, cloud files and real mailboxes have not been checked yet, so look over the list before you click, and keep a backup.

## Privacy

Nothing leaves your Mac except what you ask for: "Check for updates" asks the App Store and the websites of your apps, and "Mail" talks directly to your mail server. Your mail password is not saved. "Ask AI" sends your question to the AI you choose, with the names, paths, sizes, dates and origin of the ticked files and of the largest things inside them. It sends what is written in a file only if you press "Let it read", leaving out key files and covering what looks like a password. With Ollama nothing leaves your Mac. Besides that, when you open it or come back to it, and every hour while it is open, it asks GitHub whether there is a new version, without sending anything about you, and you can turn that off in its menu.

## Install

**[Download Panorama](https://github.com/Brothapps/panorama/releases/latest/download/Panorama.dmg)**, open the file and drag Panorama to Applications. It needs macOS 14 or later and works on Apple Silicon and Intel Macs. It is signed and checked by Apple.

### Build it yourself

It takes one command. It needs macOS 14 or later and the Swift tools (`xcode-select --install`).

```bash
git clone https://github.com/Brothapps/panorama.git
cd panorama
./build.sh          # creates dist/Panorama.app
```

Then drag `dist/Panorama.app` to Applications.

## Development

```bash
dist/Panorama.app/Contents/MacOS/Panorama --care-report    # what the clean-up would find, touching nothing
```

```bash
dist/Panorama.app/Contents/MacOS/Panorama --ask-check "$(mktemp -d)"    # checks the assistant with pretend programs
```

The texts live in `Sources/*/Resources/<language>.lproj`. `python3 tools/strings.py` checks that no translation is missing.

## Related apps

- [Cosmorama](https://github.com/Brothapps/cosmorama): frees what development tools leave behind
- [Diorama](https://github.com/Brothapps/diorama): a tidy Desktop in one click
- [Sonorama](https://github.com/Brothapps/sonorama): volume for each app
- [Botview](https://github.com/Brothapps/botview): what your coding agents are doing

## Contributing

Issues and pull requests are welcome.

## License

[MIT](LICENSE)
