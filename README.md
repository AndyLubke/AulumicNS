# Aulumic

**A bit-perfect music player for Windows.** Aulumic sends your music straight to your DAC, over WASAPI exclusive mode or your DAC's ASIO driver. Out of the box nothing is touched: resampling is off, DSD goes out as DSD, and the only thing in the way is the volume control.

**Website:** [aulumic.nl](https://aulumic.nl/)

![The main window of Aulumic](help/shots/02-dark-playing.png)

Aulumic is one program file, `AulumicNS.exe` (NS stands for Native Sound). It needs no installation and no extra DLLs: the decoders (FLAC, Apple Lossless, Monkey's Audio, WMA Lossless, MP3, AAC, Vorbis, Opus), the resampler, the loudness meter and the whole user interface are part of the program.

## What it does

**Playback**
- WASAPI exclusive mode and ASIO, with a badge and a Signal Path window that show whether the output is bit-perfect, and every stage between the file and the DAC when it isn't.
- Lossless: FLAC (.flac), WAV (.wav), AIFF (.aiff, .aif, .aifc), Apple Lossless (ALAC, .m4a), Monkey's Audio (APE, .ape) and WMA Lossless (.wma), and DSD in DSF (.dsf) and DFF (.dff) files. DSD goes out as native DSD over ASIO, as DoP, or converted to PCM.
- Lossy: MP3 (.mp3), AAC (plain AAC, in .m4a and .aac files), Ogg Vorbis (.ogg, .oga) and Opus (.opus, and inside .ogg files).
- Lossless, Ogg Vorbis and Opus files with more than two channels (5.1, for example) play as a stereo mix.
- Cue files (.cue): an album stored as one file plays as its tracks, and never shows twice. The cue sheet may also be a tag inside a FLAC or APE file. Cue files of older rips in Cyrillic, Japanese, Chinese, Korean or other code pages are recognized.
- Gapless playback, and Stop after current track.
- A resampler you can leave off, or set up in detail (quality, phase, bandwidth, anti-aliasing).
- PCM to DSD, for a DAC that treats DSD differently from PCM: all music can go out as DSD64 to DSD512.
- A full screen view and a mini player.
- A waveform in the seek bar, worked out while the track plays (nothing is stored).
- A spectrum of the music in place of the peak meter, if wanted.
- A remote control for a phone, tablet or another computer on the home network, in its web browser: what plays, the queue, the library, the playlists and some settings, also several items or a whole list at once. No app to install; off until it is switched on in Preferences > Remote control.
- ReplayGain (EBU R128) with a built-in scanner, and automatic headroom against clipping.
- An EQ in two kinds: a 5-band EQ, and a parametric EQ with up to 20 filters a channel that imports Equalizer APO, AutoEq and Room EQ Wizard profiles, with crossfeed for headphones. Both show their curve, with points to drag.

**Library and playlists**
- A library of your music folders with a tree (folders, artists, composers, albums, genres), search and virtual folders. Local folders are watched for changes.
- For classical music: the movements of a work under a heading of their own, and browsing by composer.
- Album tiles: the albums of any part of the library as covers, next to the tree.
- Playlists and auto-playlists with a query builder, M3U import and export, ratings and favourites.
- A tag editor, a check of the tags for things that don't agree, a cover viewer, a booklet viewer for PDF booklets and artist information.

**Converter**
- Aulumic Converter, a second program in the same download, converts music files into FLAC, WAV, AIFF, DSF or APE (Monkey's Audio). FLAC and APE compress without losing anything: a converted file plays back every sample of the original, bit for bit, at every compression level. It reads everything Aulumic plays: FLAC, WAV, AIFF, Apple Lossless, AAC, MP3, Ogg Vorbis, Opus, Monkey's Audio, WMA Lossless and DSD (DSF and DFF). It can change the sample rate or bit depth, convert PCM to DSD and back, and copies the tags and covers along. Your original files are never touched. It starts from Aulumic's menus, or on its own.

**Look and feel**
- Dark and light theme (or follow Windows), six accent colours, touch scrolling.
- A complete help inside the program (F1).

![The library as album tiles](help/shots/11-library-tiles.png)

## Sound quality

Bit-perfect playback is the default, and the program shows when it isn't: the Signal path badge is green with a tick when the output is bit-perfect and amber with a dot when it is processed, and the Signal Path lists every stage that touches the audio.

- **Lossless means identical:** The built-in lossless decoders are tested to give exactly the samples that were stored. Apple Lossless, Monkey's Audio, WMA Lossless and AIFF files are checked against the same audio as FLAC or WAV, bit for bit.
- **Lossy files, played as they are:** An MP3, AAC, Vorbis or Opus file is decoded to 24 bit, and what the decoder gives reaches the DAC unchanged; the Signal Path names such a file as a lossy source. Against the decoders of ffmpeg, the MP3 and AAC decoders agree to -114 dB or better and the Vorbis decoder to the last of 24 bits; the Opus decoder passes the official test files of the format.
- **One calculation, one rounding:** Whatever changes the audio (volume, ReplayGain, EQ, resampler) is calculated in 64-bit floating point and rounded once, at the very end, with dither. A 16-bit file is never rounded back to 16 bits on the way.
- **The resampler:** Own code, with a choice of linear, intermediate and minimum phase. Measured with test tones, what it adds stays below -154 dB with the default quality, and below -203 dB with the highest when the player converts up within a rate family (44.1 kHz to 88.2 kHz and higher, 48 kHz to 96 kHz and higher). Going up, the band from 20 Hz to 20 kHz comes out exactly as it went in. How it was measured, and every number for every conversion, phase and quality: [Resampler_Measurements.txt](Resampler_Measurements.txt). Against libsoxr, a widely used resampler, the output agrees to within 0.001 dB in level.
- **DSD:** Sent to the DAC unchanged, as native DSD or DoP. Converted to PCM only on request.
- **PCM to DSD, with the numbers:** An option, not a promise of better sound: it adds no detail and is never bit-perfect. What the converter adds between 20 Hz and 20 kHz is measured: noise at -118 dB for DSD64, -168 dB for DSD128 and below -200 dB from DSD256 on (16-bit audio: -98 dB, 24-bit: -146 dB), with no harmonics and no idle tones above it. How it was measured, and every number: [PcmToDsd_Measurements.txt](PcmToDsd_Measurements.txt).
- **No clipping:** With automatic headroom, an album whose peaks would not fit after resampling is lowered by exactly what it needs. Nothing is clipped and nothing is limited.

## What it doesn't do

Aulumic does one thing: it plays your own music files, unchanged, on Windows. Some things are left out on purpose, others follow from how the program is built.

- **Other lossy formats (HE-AAC, WMA):** not played; MP3, plain AAC, Ogg Vorbis and Opus are. Aulumic uses no external DLLs, so every format needs its own decoder inside the program. An HE-AAC or WMA file is refused with a message.
- **Other lossless formats (WavPack):** not at present. APE files made before Monkey's Audio 3.99, with 32 bits or with more than two channels are refused with a message.
- **SACD ISO images:** not played. DSD plays from DSF and DFF files.
- **Streaming services (Qobuz, Tidal, Spotify) and internet radio:** no. The services only open their catalogues to programs with a contract, and Aulumic plays files, not streams.
- **Network playback (UPnP / DLNA):** no. The music has to be in folders the PC can reach; a network share or NAS is fine. A phone or tablet can control Aulumic in its browser, but the sound always comes from the PC.
- **Remote control from outside the home:** no. The remote control works on the home network only, over plain http.
- **Multichannel output:** no. Lossless, Ogg Vorbis and Opus files with more than two channels play as a stereo mix; an AAC file with more than two channels is not played.
- **Shared mode and plugins:** Aulumic takes the audio device exclusively, which is what makes bit-perfect playback possible, so other programs are silent on that device while it plays. There are no VST plugins and no room correction.
- **Convolution (FIR) room correction:** no. The parametric EQ has up to 20 filters a channel; impulse response files are not read.
- **Converting to MP3, AAC or other lossy formats:** no. Aulumic Converter writes FLAC, WAV, AIFF, DSF and APE.
- **Linux and macOS:** Windows 10 and 11 only. The output and the whole user interface are built on Windows itself.

Wishes are welcome under **Discussions**, faults under **Issues**; the Support section below says what to expect.

Aulumic only changes a music file when asked to: saving tags, a cover or ReplayGain values. As with any program that does, a backup of the music collection is a good idea. Aulumic comes without warranty; see the Licence section.

## Download

Take `AulumicNS-<version>-win64.zip` from the **Releases** page of this repository, unpack it into a folder of your choice and start `AulumicNS.exe`. `AulumicConverter.exe` in the same folder is the converter; keep the two together.

- Windows 10 or 11, 64 bit.
- The program isn't signed, so Windows SmartScreen may warn the first time: choose "More info", then "Run anyway".
- Aulumic is portable: it keeps its settings and library in the folders `Data` and `Cache` next to the program file. If it can't write there, it uses `%APPDATA%\AulumicNS`. Once a day it backs up what can't be made again (ratings, playlists, settings, EQ profiles) into `Data\Backups`, keeping the last 7 versions.
- To remove it, delete the folder.

**New versions:** Aulumic can check for itself: Main menu > About > Check for updates, or at every start when that is switched on in Preferences > Network. To get an email from GitHub whenever a new version is released, sign in to GitHub, open this repository and choose **Watch > Custom > Releases**. Without a GitHub account, the releases can be followed in a feed reader at `https://github.com/Aulumic/AulumicNS/releases.atom`.

## First steps

1. **Add your music:** Main menu > Preferences > Library > Add folder.
2. **Choose the output:** click the device name at the bottom right of the main window and pick your DAC. WASAPI devices and ASIO drivers share one list.
3. **Play:** double-click an album or a track.

Press F1 for the help.

### Artist biographies

Artist Info shows the introduction of the artist's Wikipedia article, without any set-up. It finds the article through MusicBrainz and Wikidata, so artists who share a name are told apart by their albums. Without an English article it shows the one in a second language (taken from Windows, or chosen in Preferences > Network), and without any article a one-line description from Wikidata. Pictures come from Wikimedia Commons, with their author and licence named. With a Last.fm API key the text comes from Last.fm, which knows more artists. Since December 2026 Last.fm gives biographies only to keys whose owner has a Pro subscription (paid); with one, create an API account at [last.fm/api](https://www.last.fm/api) and paste the key into Preferences > Network. A key without Pro gets Wikipedia's text.

### Remote control

Switch it on in Preferences > Remote control, open the address shown there on the phone or tablet (or scan its QR code) and enter the code once. The first time, Windows asks whether Aulumic may use the network: allow it for private networks only. The remote control answers only devices on the home network.

## Support

Aulumic is a hobby project of a retired developer, shared as it is. There's no support, and no promise of fixes or new features.

Faults can be reported under **Issues**, wishes and experiences under **Discussions**. They're read, but may go unanswered.

The help inside the program (F1) explains every window and setting, and has a chapter on solving problems. And you're free to change the program yourself: that's what the licence is for.

## Building from source

You need [Lazarus](https://www.lazarus-ide.org/) 4.8 with Free Pascal 3.2.2, 64 bit. The only package used is the LCL, which comes with Lazarus.

```
lazbuild --build-mode=Release AulumicNS.lpi
```

The program is written to `bin\Release\AulumicNS.exe`. The converter is built the same way with `lazbuild --build-mode=Release AulumicConverter\AulumicConverter.lpi` and is written to `AulumicConverter\bin\Release\AulumicConverter.exe`. Use `--build-mode=Debug` for a build with range checks and a memory leak report (`heaptrc.log`). You can also open `AulumicNS.lpi` in Lazarus and press F9.

The tests (FPCUnit, nothing is played on a device):

```
lazbuild Tests\AulumicNSTests.lpi
Tests\lib\x86_64-win64\AulumicNSTests.exe --all --format=plain
```

## What is where

| Folder | Content |
|---|---|
| `src\gui` | The user interface library: controls, lists, menus, theme and vector icons, drawn with Direct2D and DirectWrite |
| `src\app` | The program: main window, dialogs, settings |
| `src\audio` | The engine: decoders, resampler, WASAPI and ASIO output, DSD, loudness |
| `src\library` | The music library: database, scanner, queries, folder watching |
| `src\tags` | AulumicTag: reading and writing tags (a fork of OvoTag) |
| `help` | The help text (Markdown) and its screenshots, built into the program |
| `AulumicConverter` | Aulumic Converter: its window, the conversion, the FLAC, APE and DSF writers, its tests. It is built from the units in `src` |
| `Tests` | The test program |
| `Tools` | Development tools: an audio simulator, a library benchmark, check scripts |

All windows are built in code; there are no `.lfm` form files.

## How it was made

Aulumic is the work of Andy: built on his earlier, hand-written player of the same name, and developed further with the help of Claude Code (Anthropic's AI coding assistant).

## Licence

Copyright © 2026 Andy.

Aulumic is free software: you can redistribute it and/or modify it under the terms of the **GNU General Public License, version 3**, as published by the Free Software Foundation. It is distributed in the hope that it will be useful, but **without any warranty**; without even the implied warranty of merchantability or fitness for a particular purpose. See [LICENSE](LICENSE) for the full text.

Parts by others, and their licences, are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). In short:

- **AulumicTag** (`src\tags`) is a fork of OvoTag, Copyright © 2011 Marco Caselli, under a modified LGPL.
- **The MP3 decoder** follows minimp3 by lieff, which is in the public domain (CC0).
- **The AAC decoder** follows FAAD2, under the GNU General Public License, version 2 or later. Code from FAAD2 is copyright (c) Nero AG, www.nero.com.
- **The Monkey's Audio decoder** and the converter's APE encoder follow the Monkey's Audio SDK by Matthew T. Ashland (BSD licence).
- **The Vorbis decoder** follows the Vorbis specification, with stb_vorbis by Sean Barrett (public domain) and libvorbis of the Xiph.Org Foundation (BSD licence) as references.
- **The Opus decoder** follows libopus (BSD licence, Xiph.Org and others) and RFC 6716.
- **The WMA Lossless decoder** and the reader of .wma files follow FFmpeg (GNU Lesser General Public License, version 2.1 or later; used under the GPL, version 3).
- **ASIO** is a trademark and software of Steinberg Media Technologies GmbH.
