<p align="center"><img src="docs/icon.png" width="128" alt="Watch Mic icon: a watch with a microphone on its screen"></p>
<h1 align="center">Watch Mic for Mac</h1>
<p align="center"><b>Your Apple Watch as your Mac's microphone.</b><br>Like Continuity Camera, but for your voice.</p>
<p align="center"><a href="README.pt-BR.md">Português</a></p>

Pick **Apple Watch** as the microphone in any Mac app. When the app starts to listen, the watch starts by itself. When the app stops, so does the watch. You can walk around the room and talk to a call, to dictation or to a voice assistant.

## What it does

- **Nothing to press.** The Mac opens Watch Mic on the watch the moment an app uses the microphone.
- **Works everywhere.** It is a normal microphone in Sound settings, so every app can use it.
- **Keeps the start of your sentence.** While Watch Mic is open it holds the last 3 seconds on the watch, and sends the part from when the app opened the microphone.
- **Mute with one tap** on the watch. What you say while muted never leaves the watch.
- **Echo filter** (optional). When your Mac plays through speakers or a TV, only a voice close to the watch gets through, so you can talk over it. Assistants do not hear themselves.
- **Saves battery.** After 5 minutes without use the microphone turns off. The next app that needs it wakes it up. While the watch charges it stays on, because a watch off your wrist locks itself, and a locked watch cannot be woken up from the Mac.

## What you need

- An Apple Watch with watchOS 10 or later, on your wrist and unlocked, and a Mac with macOS 14.4 or later (tested on macOS 27), on the same Wi-Fi
- [Xcode](https://apps.apple.com/app/xcode/id497799835) with your Apple Account under Settings > Accounts. A free account works, but Apple makes its apps stop after 7 days, and then you run the installer again
- [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) on the watch

There is no App Store version. Apple does not let a closed watch app turn on the microphone, so Watch Mic uses Xcode's developer connection to open it.

## Install

```sh
git clone https://github.com/ritteralvaro/watch-mic-for-mac.git
cd watch-mic-for-mac
./install.sh
```

The Mac asks for your password once, to add the microphone. Then open Watch Mic on the watch, allow the microphone, and choose **Apple Watch** as the microphone in your app. To update, run `git pull` and `./install.sh` again. To remove it, run `./uninstall.sh`.

## How fast it is

Measured in two days of real use, on an Apple Watch SE 3 and a MacBook Air:

| | Typical | Slow (1 in 10) |
|---|---|---|
| Voice from the watch to the Mac | 0.05 s, plus a 0.25 s buffer | 0.09 s, plus the buffer |
| First words after an app opens the microphone, Watch Mic already open | 0.8 s | 1.8 s |
| Opening Watch Mic when it is closed | 11 s | 20 s |

So the first use after a break takes a while. After that it is quick.

## Privacy and safety

- On battery, your voice goes from the watch to your Mac through your iPhone, because watchOS keeps the Wi-Fi of the watch mostly off. While the watch charges, it goes straight to the Mac over your Wi-Fi. Either way it is encrypted from the watch to the Mac. There is no server and no account, and nothing is recorded.
- Each packet is encrypted with AES-GCM. The key is made on your Mac when you install, and is only on your Mac and your watch. Packets that are old or sent twice are refused.
- Someone on the same Wi-Fi can see your Mac's local address and whether an app is using the watch microphone, but not what you say.
- The echo filter needs the macOS permission to record system audio. It only looks at how loud the Mac plays.

## How it works

| Folder | What is in it |
|---|---|
| `Relogio` | The watch app. It sends 16 kHz audio in short HTTP requests, over its own Wi-Fi connection while the watch charges and through `URLSession` otherwise |
| `Mac` | The receiver. It runs in the background, puts the audio in order, filters echo and opens the watch app |
| `Driver` | The virtual microphone, an audio driver in one C file |
| `Teste` | Tests. `Teste/tudo.sh` runs all that need no watch |

The code, its comments and the log (`~/Library/Logs/MicRelogio.log`) are in Portuguese.

## Good to know

- It was tested on one watch and one Mac. If it fails on yours, please open an issue with the end of the log.
- [WristMic](https://github.com/BarrySong/WristMic) does a similar job, with a Mac app to pair the watch. You start it on the watch.

## License

[MIT](LICENSE). Watch Mic is not made or endorsed by Apple. Apple Watch, Mac and Continuity Camera are trademarks of Apple Inc.
