<!--
===============================================================================
  AULUMICNS HELP - MARKDOWN (rendered by AuHelp)
===============================================================================
  # Topic / ## Sub topic   -> in the topic list on the left
  ### Minor heading
  - item / "  - item"      -> bullets (two levels);  1. item -> numbered
  > text                   -> note box
  | a | b |                -> table (header row when followed by |---|)
  **bold**  *italic*  `code`     \*  \`  \\  escapes
  ![Caption](name)         -> a screenshot: help\shots\<name>.png, built into
                              the exe by Tools\MakeHelpShots.ps1
  HTML comments            -> ignored (like this block)
===============================================================================
-->

# Aulumic overview

Aulumic is a free music player for Windows. It sends the music straight to the DAC, over WASAPI exclusive mode or the DAC's ASIO driver. Out of the box nothing is touched: resampling is off, DSD goes out as DSD, and the only thing in the way is the volume control.

With the volume at 100 % and nothing else switched on, the DAC gets the audio exactly as it's stored in the file (bit-perfect). The Signal path badge in the top banner is green with a tick when that's the case right now and amber with a dot when it isn't; click it to see the whole signal path. See *Configuring bit-perfect playback*.

When something does change the audio, such as the volume, ReplayGain, the EQ or the resampler, it is calculated in 64-bit floating point and rounded once, at the very end. The figures are in Audio concepts.

![The main window while an album plays](02-dark-playing)

The parts of the window are explained one by one in The main interface.

The whole program is one file, `AulumicNS.exe`. The NS stands for Native Sound, because the audio reaches the DAC as it is in the file. The library, playlists and settings live in a Data folder next to it, so it runs from any folder or a USB stick.

# Getting started

![Preferences: Library, where the music is added](24-prefs-0)

1. **Add music:** Open Preferences (the gear in the title bar, or Ctrl+P). On the Library page, click Add folder and choose the folder that holds the music. The scan starts right away.
2. **Choose the output:** Click the device name at the bottom right of the main window and pick the DAC. WASAPI devices and ASIO drivers share one list.
3. **Play:** Double-click an album or a folder in the library on the left (in the tree, or an album tile), or drag it onto the playlist on the right.

## WASAPI or ASIO?

![Preferences: Output](24-prefs-4)

- **WASAPI exclusive:** Works with any DAC that has a Windows driver. It's the one to start with.
- **ASIO:** Needs the ASIO driver from the DAC's maker. Choose it to have DSD sent as native DSD instead of DoP, or when WASAPI gives dropouts.

Both skip the Windows mixer, so neither changes the audio.

# Features

![The main window](02-dark-playing)

- **Bit-perfect output:** WASAPI exclusive mode and ASIO skip the Windows mixer, so Windows doesn't resample or change anything. Over ASIO, DSD can go to the DAC as native DSD.
- **Sample rate switching:** The DAC is switched to the sample rate of each track (from 44.1 kHz to 192 kHz, for example), so Windows never has to convert it.
- **File formats:** FLAC, WAV, AIFF, Apple Lossless, Monkey's Audio, WMA Lossless, DSD (DSF and DFF), MP3, AAC, Ogg Vorbis and Opus, and albums split by a cue file. The details are in Supported files.
- **Gapless playback:** No pauses or clicks between tracks that run into each other, as on live albums, concept albums or classical works.
- **Volume:** Leave the volume to the DAC for bit-perfect playback, or use the built-in volume control.
- **Library:** Browse by folder, artist, album, genre or composer, in a tree or as album tiles. Search, edit tags and covers, and combine folders with Virtual Folders. New and changed files show up by themselves.
- **Classical music:** The movements of a work are grouped under the name of the work, and the library can be browsed by composer.
- **Tools:** A ReplayGain scanner (EBU R128), a check of the tags for things that don't agree, a booklet viewer, a cover viewer, artist biographies and pictures, and an EQ: a 5-band EQ and a parametric EQ that reads headphone and room correction profiles, with crossfeed for headphones.
- **Converter:** Aulumic Converter, a separate program that comes with Aulumic, converts music files into FLAC, WAV, AIFF, DSF or APE.
- **Resampling:** Optional, with linear, intermediate or minimum phase filters. With Headroom set to Automatic, an album whose peaks wouldn't fit after resampling is lowered just far enough.
- **PCM to DSD:** Optional. PCM files, and DSD files converted to PCM, can go to the DAC as DSD64 to DSD512.
- **Playback priority:** Windows is asked to give the audio priority, so dropouts are less likely when the PC is busy.
- **Look and feel:** Dark and light theme (or follow Windows), six accent colours, icons that stay sharp at every screen scaling, and one text size for all windows.
- **Waveform:** The seek bar shows the loud and quiet parts of the playing track.
- **Spectrum:** A spectrum of the playing music in place of the peak meter, in the banner and in full screen.
- **Full screen and mini player:** Now Playing over the whole screen, for a TV across the room, and a small player that stays on top of other programs.
- **Remote control:** A phone, a tablet or another computer on the home network controls playback, the queue, the library, the playlists and some settings in its web browser.
- **Touch screens:** Swipe to scroll the library, the playlist, the help and Preferences, and to turn the pages of a booklet.

While Aulumic plays, it has the device to itself: the browser and the sounds of Windows stay silent on that device.

# Supported files

![The Signal Path names the format of the playing file](44-signal-path)

Aulumic plays music files from local and network drives; there's no internet radio or streaming.

- **Lossless:** FLAC (.flac), WAV (.wav), AIFF (.aiff, .aif, .aifc) and Apple Lossless (ALAC, in .m4a files), up to the highest resolutions, DXD included. AIFF files must be uncompressed (the usual kind). WAV files of more than 4 GB (RF64) play too; their tags can't be edited.
- **Monkey's Audio:** APE files (.ape) made with Monkey's Audio 3.99 or later: 8, 16 and 24 bit, mono and stereo.
- **WMA Lossless:** Windows Media Audio Lossless files (.wma), 16 and 24 bit, from mono up to eight channels. An album plays without gaps, and Properties edits the tags. Other kinds of .wma file (WMA, WMA Pro, WMA Voice) and copy-protected files don't play; such a file is refused with a message.
- **DSD:** DSF (.dsf) and DFF (.dff) files.
- **MP3:** .mp3 files, mono and stereo, at every sample rate and bit rate. An album plays without gaps when its files say how much silence the encoder added (files made with LAME do). The banner and the Signal Path show the bit rate where other files show a bit depth; for a variable bit rate it is the average.
- **AAC:** Plain AAC (AAC-LC), mono and stereo, in M4A files (.m4a) and in raw AAC files (.aac). An M4A file plays without gaps when it says how much silence the encoder added. The bit rate is shown as for MP3, and Properties edits the tags of both kinds of file. HE-AAC files won't play; such a file is refused with a message.
- **Ogg Vorbis:** .ogg and .oga files, from mono up to eight channels, at every sample rate. An album plays without gaps. The bit rate is shown as for MP3, and Properties edits the tags.
- **Opus:** .opus files, and Opus inside .ogg and .oga files, from mono up to eight channels. Opus always plays at 48 kHz, whatever rate the original recording had. The gain stored in the file is applied, and its loudness values (R128) count as ReplayGain values. An album plays without gaps; bit rate and tags as for Vorbis.
- **Cue files:** An album stored as one music file with a cue file (.cue) beside it shows and plays as separate tracks, with no gaps between them.
  - **Inside the music file:** A cue sheet stored in the tag CUESHEET of a FLAC file, or in the tag Cuesheet of an APE file, works the same way. A cue file beside the music file comes first.
  - **Never twice:** Each music file appears once, as itself or as its tracks. A cue file that names one file per track is ignored.
  - **Tags:** Title, artist and track number come from the cue sheet; Properties can't edit them.
  - **Older cue files:** A cue file that isn't Unicode is read in its own code page: Western, Central European, Cyrillic, Japanese, Chinese or Korean. Preferences > Library > Cue files sets one by hand.
  - **ReplayGain:** Values in the cue sheet are used; the scanner leaves these tracks out.
  - **DSD:** DSD files aren't split.
- **M4A files:** Hold Apple Lossless or AAC; both play.
- **More than two channels:** FLAC, WAV, AIFF, Apple Lossless, WMA Lossless, Ogg Vorbis and Opus files with more channels (5.1, for example) are mixed to stereo; the Signal path badge is then amber. A DSD file with more than two channels is converted to PCM for this, also when Play DSD natively is on.
- **Low sample rates:** A file below 44.1 kHz (some MP3, AAC and Vorbis files) that the DAC doesn't take is resampled to 44.1 or 48 kHz; the Signal path badge is then amber.

# The main interface

![The main window](02-dark-playing){1=mainmenu 2=preferences 3=banner 4=search 5=libview 6=selector 7=sortdir 8=view 9=manager 10=tree 11=playlist 12=transport}

From top to bottom; the numbers are those in the picture:

{1} **Main menu:** The button with the three lines at the left of the title bar (or F10 or Alt) opens all main functions and tools:

- **File:** Add files or a folder to the playlist.
- **Playback:** Play, stop, previous and next, the shuffle and repeat modes, the EQ, and Jump to Now Playing. Stop after current track stops playback when the playing track ends; the Stop button is marked until then, and Play goes on with the next track.
- **Now playing:** The Cover Art Viewer, Artist Info, the Booklet Viewer, the Signal Path and Favourite for the playing track: what a click in the Now Playing banner does, without the mouse.
- **Library:** Search, refresh, rescan and the library folders.
- **Playlist:** New playlist, the Playlist Manager, import and export, expand or collapse all albums, remove dead items and clear the playlist.
- **View:** The switches that are changed now and then, without opening Preferences: dark or light mode and the accent colour under Theme, Compact rows, Meter (off, the peak meter or the spectrum), Waveform in the seek bar, Keep album headers in view, Cursor follows playback and Library as tiles. Below them: Full screen and Mini player.
- **Tools:** Properties, Calculate ReplayGain for the library, Check tag consistency of the library, the log and the Debug Play Queue. The two library tools work on the whole library; for a selection they're in the right-click menus. Convert audio files opens Aulumic Converter with an empty list. To convert an album, some tracks or a whole folder, right-click them in the library or the playlist and choose Tools > Convert to another format. The converter has its own help (F1).
- **Below these:** Preferences, Help, About and Quit.
- **About:** Check for updates asks GitHub for the latest version and, when there's a newer one, offers to open its download page.

{2} **Preferences:** The gear at the right of the title bar opens Preferences (also with Ctrl+P), where all settings are.

{3} **Now Playing banner:** Shows the cover, title, album, genre, the credited artists, performers and composers, and the audio format of the playing track, with the meter at the right. Right-click it for Open folder and the choice of meter.

- **Cover & album title:** Click the cover or the album title to open the Cover Art Viewer.
- **Artists, performers & composers:** Click a name to open Artist Info.
- **Signal path badge:** Green with a tick while the DAC gets the file's samples unchanged, amber with a dot otherwise. Click it to see the Signal Path.
- **Booklet & favourite:** If the album folder contains a PDF booklet, a Booklet icon appears; click it to read the booklet. Click the Heart to mark the playing album as a favourite.
- **Output sample rate:** Click the output rate on the right of the banner to choose another resampling target rate.
- **Sizes:** Drag the lower edge of the banner to make it smaller or larger, and the border between the library and the playlist to change their widths.

{4} **Search bar:** Filters the library on title, artist, album artist, composer, performer, album, genre and folder. Accents are ignored (searching for *Dvorak* also finds *Dvořák*), and so are full stops and commas (*op 27* finds *Op. 27*, *js bach* finds *J.S. Bach*).

{5} **Tree or tiles:** The two buttons next to the search bar switch the library pane between the tree and album tiles. Ctrl+G and Main menu > View > Library as tiles do the same.

**Rescan button:** The round arrow at the right of this row checks the library folders for new, changed and removed files (Ctrl+F5).

{6} **Playlist selector:** Switches between the playlists. To create, rename or delete playlists, open the Playlist Manager.

{7} **Sort:** Two buttons set the order of the albums in this playlist.

- **The button with the name:** Chooses the order: Playlist order (the order in which the music was put in), Artist, Album, Year (the oldest first) or Added to library (the newest first).
- **The arrow button:** Reverses that order.
- **A sort is a view:** It changes the order on the screen and of playback. The order in which the music was added is kept, and Playlist order brings it back.
- **While sorted or reversed:** Albums can't be dragged to another place, and added music goes to its place in the order.
- **Remembered:** Each playlist keeps its choice.

{8} **View & edit:** The playlist's View button changes how the playlist is grouped and shown; the pencil {9} opens the Playlist Manager. In the View menu:

- **Grouping:** By album, By folder or Flat list.
- **Album header format, Track format:** A few common formats, and Choose fields, which opens the boxes described under Playlist Editor. The album header format applies only while the playlist is grouped By album, and the track format not in a flat list.
- **Work headings:** Switches the headings of works on or off for all playlists.
- **Text size:** The minus and plus buttons make the text of the playlist smaller or larger, and the button beside them puts the standard size back. The same line is in the playlist's right-click menu, and `Ctrl + Plus` and `Ctrl + Minus` do the same.

{10} **Library pane:** The music collection, grouped by folder, artist, album or genre, as a tree or as album tiles {5}. A library folder on a drive that isn't connected keeps its tracks in the library.

- **Groups:** The Show entry of the right-click menu switches the groups Artists, Composers, Albums and Genres on or off at once. The same four switches are in Preferences > Main window.
- **Composers:** This group is off at first. It lists the composers from the composer tag, each with their albums; a track with several composers appears under each of them. Albums are named with their artist there, so different recordings of the same work stay apart.
- **Virtual Folders:** A folder includes the Virtual Folders inside it; see Virtual Folders.
- **Refresh:** F5 reads the selected folder again from the library and brings the playlist up to date.

{11} **Playlist pane:** The tracks of the selected playlist. Click the stars to rate a track or a whole album; click the cover in an album header to open the Cover Art Viewer.

- **Album headers:** While scrolling through a long album, its header stays at the top of the list. Keep album headers in view (Main menu > View, or Preferences > Playlists) switches this off.
- **Flat list:** The view Flat list shows the tracks as a table.
  - **Sorting:** Click a heading to sort by that column, and again to reverse. Equal values keep the order of the column sorted before: click Album, then Artist, to have each artist with their albums in order. A click on # brings back the playlist order.
  - **Columns:** Right-click the headings to choose them; album artist, year, genre, format, plays, last played and added are there too.
  - **Remembered:** Each playlist keeps its own columns, widths and sort. As with the album sort, the order in which the music was added is kept, and tracks can't be dragged while a column sort is on. The track format isn't used in a flat list.
- **Works:** The movements of a classical work are grouped under the name of the work; see Works further down.

Drag tracks or folders here from the library or from Windows Explorer; they are inserted where they are dropped, and an album is never split. Drag tracks inside the playlist to change the order. Hold Ctrl while dropping from Explorer to replace the playlist and start playing.

Remove dead items (right-click menu) takes out the tracks whose files are gone. Tracks on a drive that isn't connected, or on a NAS that doesn't answer, are kept.

{12} **Transport controls:** Shuffle, Stop, Previous, Play/Pause, Next, Jump to Now Playing and Repeat, with the seek bar above them. The seek bar shows the waveform of the playing track: it fills in from the left a moment after the track starts. Click or drag in it to go to another place. Right-click it for Stop after current track, Waveform in the seek bar and Show remaining time, which makes the time at its end count down.

**Output & audio controls:** Click the device name to choose the output device, the sliders icon to open the EQ (the arrow beside it chooses between off, the 5-band EQ and the parametric EQ's profiles), or the speaker icon to change or mute the volume.

![Searching the library](09-library-search)

While typing in the search bar, the library shows only what matches, with the albums and tracks found.

![The library as album tiles](11-library-tiles)

**Album tiles:** A second way to look at the library: the albums as covers. The tree still decides which albums are shown.

- **What is shown:** The albums under the node selected in the tree: a genre, an artist, a composer, or a folder (with the albums of the Virtual Folders inside it). With the top node of a group selected, all albums are shown.
- **The path:** A line above the tiles shows where they come from (*Folders > Music > Jazz*), or All albums. Click a part to go up to it; the first part and the cross at the end show all albums. With the keyboard: Tab to the path, Left and Right to choose a part, Enter to go there.
- **Order:** Two buttons at the right end of the line above the tiles, as above the playlist. The button with the name chooses the order: Artist, Composer, Album, Year (the oldest first), Added to library (the newest first) or Folder (as in the tree). The arrow next to it reverses the order.
- **Buttons on a tile:** One plays the album, the one with the three dots opens the tile's menu. With several tiles selected, they act on all of them.
- **Size:** Tile size in the right-click menu of a tile, `Ctrl + Plus` and `Ctrl + Minus`, or Preferences > Appearance > Pane sizes.
- **Using a tile:** A tile stands for all tracks of its album. Double-click plays it (or shows it in the tree, as set for the double click in Preferences), drag it onto the playlist to add it, right-click for the menu: Play, Add to and Replace current playlist, Add to playlist, Open folder, Show in tree, Tools (ReplayGain, the tag consistency check and the conversion), Tile size and Properties. Several tiles can be selected with Ctrl and Shift.
- **Search:** The search bar fills the tiles with the albums found. For an album found by some of its tracks, the menu entry Show in tree shows those tracks.
- **Typing a letter:** Jumps to the next tile that starts with it - the artist when the tiles are sorted by artist, the composer when sorted by composer, else the album.
![The works of a classical album in the playlist](12-playlist-works)

**Works:** In classical music an album holds a few large pieces, each cut into several tracks: the movements of a concerto or a symphony. In the playlist such tracks get a heading with the name of the work above the first of them, and show only their own part under it: *I. Allegro* under *Symphony No. 5*.

- **Where the work comes from:** From the Work field of the tags (see Properties). Without it, from the titles, when two or more tracks in a row begin with the same text and a colon.
- **Select work:** In the right-click menu of a track, it selects all tracks of its work, to play, rate or add them together.
- **Switching it off:** Work headings in the playlist's View menu. The flat list never has these headings.

# Full screen and mini player

![The full screen view](53-full-screen)

Two other views of what plays: one for a screen across the room, one that takes little room on the desktop.

## Full screen

- **Opening and leaving:** F11, Main menu > View > Full screen or the button with the four corners in the title bar. Escape, F11 or the button with the four corners at the top right go back to the main window.
- **Meter:** The peak meter at the right, or the spectrum under the text, as chosen under Main menu > View > Meter.
- **Controls:** The seek bar and the buttons for previous, play / pause and next. The buttons and the pointer go after three seconds without the mouse and come back when it moves.
- **Right-click menu:** The same anywhere on the screen: Stop after current track, Waveform in the seek bar, Show remaining time, Cover colours in the background and the choice of meter.
- **Keys:** The playback keys work as in the main window: Space, Ctrl with the arrow keys, Ctrl+M and the media keys.
- **Closing Aulumic:** The power button in the top right corner, Ctrl+Q or Alt+F4. Closed in full screen, Aulumic starts in full screen.

## Mini player

![The mini player](54-mini-player)

- **Opening and leaving:** F12, Main menu > View > Mini player or the button with the small window in the title bar. Escape, F12, the button with the four corners or a double click on the cover bring it back.
- **On top:** The mini player stays above other programs. Drag it by its surface; it opens where it was the last time.
- **Controls:** The seek bar, the buttons for previous, play / pause and next, and the volume. Right-click the seek bar for the same menu as in the main window.
- **Closing:** The cross closes Aulumic.

# Remote control

![Preferences: the remote control](24-prefs-10){1=85,15 2=57,27.8 3=49.5,30 4=70,38.8 5=59,63 6=70,74.8}

A phone, a tablet or another computer on the home network controls Aulumic in its web browser; nothing is installed on it.

## Switching it on and connecting

- {1} **Remote control:** Enable remote control in Preferences > Remote control; it is off until it is switched on. Windows then asks once whether Aulumic may use the network: allow it for private networks.
- {2} **Address:** What to type into the browser of the phone or tablet, with Copy beside it. The QR code holds the same address for the phone's camera.
- {3} **Code for a new device:** Six digits, asked once on each phone or tablet, together with a name for it. New code makes another one; devices already connected stay connected.
- {4} **State:** Whether the remote control is running, or why not, for example when another program uses the port.
- {5} **Devices:** Every phone or tablet that was let in, with Connected or the time it was last used. Remove ends its access at once; it then needs the code again.
- {6} **Port:** 8080, changed only when another program uses that port.
- **On the home screen:** Add to Home screen in the browser's menu puts a shortcut to the remote control on the home screen of a phone or tablet. It opens in the browser, with its address bar.
- **Full screen:** Full screen, beside the Settings tab, hides the browser's bars. Exit in the same place ends it, as do the back gesture and loading the page again. iPhones don't offer it.

## The five tabs

- **Playing:** Cover, title, artist and album, the file's format and, when the signal is changed, what is done to it (as in the banner's rate line), the state of the signal path, the rating and the heart, the position, previous / play / next and the volume. A tap on the rating that is set takes it away. A tap on the artist and album opens the album or the artist in the Library tab. The volume follows its knob when it is dragged; a tap beside the knob makes it 2 % louder or quieter.
- **Queue:** The tracks of the playlist that plays, in the order they play, marked Played, Playing and Next, with the tracks of each album under a heading with its cover. A tap on the title at the top brings the playing track into view, and a tap on an album's heading plays that album. The button beside Select shows or hides the album headings, in the queue and in the playlists alike; a queue of single tracks is a plain list. A tap on a track plays it or removes it from that playlist; the playing track and the tracks of an auto-playlist can't be removed.
- **Library:** The albums as tiles, or the library level by level as in the library tree; the two buttons at the top switch between them. The arrow in front of the path goes one level up, and a tap on the Library tab itself goes back to the top. Two fingers moved apart or together on the tiles make them larger or smaller; with a mouse, the two buttons above the tiles or Ctrl and the wheel do. The search finds albums as tiles and tracks as a list; in the list the tracks found are grouped under their albums, with the number found at the right of each album, and a tap on an album offers the same choices for its tracks. A tap on an album or a track, or on the button with three dots at the end of a row, offers Play now, Play next, Add to queue and Add to playlist (the playlists, not the auto-playlists). Play now replaces the Default playlist, as Play in the library does; Play next needs shuffle off and a playlist in the order it was filled.
- **Several at once:** Select at the top of the Queue and Library tabs and of a playlist turns a tap into a tick, for up to 100 rows; a tap on an album's heading ticks all its tracks, or unticks them. All in the bar under the list ticks every row, however long the list is; up to 100 of them can then be unticked, and None clears them. The bar then removes the ticked tracks from the playlist (in the Queue tab), or plays the ticked rows now, plays them next, adds them to the queue or adds them to another playlist, in the order of the list (in the Library tab and a playlist; the playlist itself stays as it is). Play now fills the Default playlist, so a selection made in the Default playlist itself offers only Play next and Add to queue. Cancel or Escape ends it, and so does another list, view or tab.
- **Stars and heart:** The sheet a tap on a track opens - in the queue, a playlist or the tracks of the library's list - shows the track's rating and heart and changes them as on the Playing tab. The heart is the album's, as in Aulumic: on, it gives the track five stars, and the album's tracks without a rating too. The sheet of an album's heading does the same for every track of the album in the library; while the tracks have different ratings it says Mixed, and setting stars then asks first. An album whose tracks all have a rating of 1 to 4 stars can't take the heart without one of them changing, so the heart stays off there.
- **Find:** The magnifier at the top of the Queue tab and of a playlist opens a line for a text. The list goes to the first track whose title, artist or album holds it and marks it, with the number of matches beside the text; the arrows go to the next and the previous match (Enter and Shift+Enter with a keyboard). The list itself stays complete. The cross or Escape closes the line.
- **Playlists:** The playlists, then the auto-playlists. A tap shows the tracks of one, under album headings as in the queue; Play plays it from the start, a tap on a track plays it from there, a tap on an album's heading plays it from that album, and Aulumic shows that playlist.
- **Settings:** The EQ (off, the 5-band EQ or a parametric EQ profile), the 5-band EQ's presets, ReplayGain, shuffle, repeat and Stop after current track. Theme and accent colour belong to the phone or tablet alone. The last line names the version of Aulumic that answers.
- **Layout:** On a phone held upright the tabs are at the bottom. On its side, and on a tablet or a computer, they are at the left; on a wide screen Playing stays in view beside the other tabs.
- **Keys:** In the browser of a computer, Space plays and pauses, N and P go to the next and the previous track, the left and right arrow keys move 10 seconds and the up and down arrow keys change the volume. 1 to 5 show the five tabs, and / goes to the library's search or opens the find line of the queue or the playlist shown.

## Good to know

- **Home network only:** The phone or tablet has to be on the same network as the PC; the remote control isn't reachable over the internet.
- **Not encrypted:** The connection is plain http, which suits a home network. The code keeps other devices out.
- **Several at once:** Every connected device shows the same state, and the last tap counts.
- **While a window is open:** Changes to playlists and to the sound settings wait until the open window in Aulumic is closed.
- **A new address:** When the router gives the PC another address, Preferences and the QR code show the new one, and the phone or tablet needs it once.

# Signal Path

Click the Signal path badge in the banner to see every stage between the file and the DAC. A stage that changes the signal is amber and has a dot at its icon.

![The signal path of a processed DSD stream](44-signal-path)

- **Green:** The stage passes the signal on unchanged (for example "Resampler: Bypassed").
- **Amber:** The stage changes the signal (for example ReplayGain, the EQ, the resampler or a volume below 100 %).
- **Grey:** The source file and the output device.

The stages are the source file, the decoder or the DSD transport (DoP, native DSD or DSD to PCM), the downmix of a file with more than two channels, ReplayGain, the 5-band EQ, the parametric EQ, the resampler, the conversion of PCM to DSD, the volume, dither or the bit depth, warnings such as clipping or dropouts, and the output format the device accepted. When the summary at the top says **Bit-perfect**, the DAC gets the file's samples unchanged.

# Keyboard shortcuts

![Preferences: Shortcuts lists them all](24-prefs-11)

All shortcuts are also listed in Preferences > Shortcuts.

## Playback & navigation

- **Play / pause:** `Space` or `Media Play/Pause`
- **Stop:** `Media Stop`
- **Stop after current track:** `Ctrl + E`
- **Next / previous track:** `Media Next` / `Media Previous`
- **Seek forward / backward:** `Ctrl + Arrow Right` / `Ctrl + Arrow Left`
- **Volume up / down:** `Ctrl + Arrow Up` / `Ctrl + Arrow Down`
- **Mute:** `Ctrl + M`
- **Shuffle / repeat:** `Ctrl + S` / `Ctrl + R`
- **Jump to Now Playing:** `Ctrl + J`
- **Play selected item:** `Enter`
- **Jump to a row:** Type the first letters of its name (library tree, album tiles and playlist)
- **Rate the selected playlist tracks:** `Ctrl + 1` ... `Ctrl + 5` (on a group header: the whole album); `Ctrl + 0` clears the rating
- **Change text size of a pane:** `Ctrl + Plus` / `Ctrl + Minus`, for the pane that has the focus (album tiles: their size)

## Application controls

- **Main menu:** `F10` or `Alt`
- **Search:** `Ctrl + F`
- **Library as tree or album tiles:** `Ctrl + G`
- **Full screen on / off:** `F11`
- **Mini player on / off:** `F12`
- **Switch between library and playlist:** `Ctrl + Tab`
- **Add files:** `Ctrl + O`
- **Preferences:** `Ctrl + P`
- **Playlist Manager:** `Alt + P`
- **Properties (tag editor):** `Alt + Enter`
- **EQ:** `Ctrl + T`
- **Compare the EQ with off:** `Ctrl + Shift + T`
- **Refresh library and playlist:** `F5`
- **Rescan library:** `Ctrl + F5`
- **Show log:** `Ctrl + L`
- **Show Debug Play Queue:** `Ctrl + D`
- **Help:** `F1` (in a dialog: the help of that dialog, as the question mark in its title bar)
- **Quit:** `Ctrl + Q` / `Alt + F4`

## Shortcuts in dialogs

- **OK / Save:** `Enter`
- **Cancel / Close:** `Esc`

## Shortcuts in text fields

- **Cut / copy / paste:** `Ctrl + X` / `Ctrl + C` / `Ctrl + V`
- **Select all:** `Ctrl + A`
- **Menu:** Right-click, `Shift + F10` or the menu key: Cut, Copy, Paste, Delete and Select all

## Shortcuts in the Playlist Manager

- **New playlist:** `Ctrl + N`
- **Edit selected playlist:** `F2`
- **Remove selected playlists:** `Del`
- **Show selected playlist:** `Enter` (or double-click)
- **Close:** `Esc`

## Shortcuts in Artist Info

- **Edit biography / finish editing:** `F2` (`Esc` also finishes editing)
- **Reload from online sources:** `F5` (not while editing; a chosen picture and an edited biography are kept)
- **Choose artist picture:** `Ctrl + O`
- **Paste artist picture:** `Ctrl + V`
- **Copy artist picture:** `Ctrl + Shift + C`
- **Remove artist picture:** `Del` (asks first; not while editing)
- **Close:** `Esc` (changes are saved automatically)

## Shortcuts in the Booklet Viewer

- **Next / previous page:** `Arrow Right` / `Arrow Left`, `Page Down` / `Page Up`, `Space`, or the mouse wheel
- **First / last page:** `Home` / `End`
- **Zoom in / out:** `+` / `-`, also with `Ctrl`, or `Ctrl + Mouse Wheel`; double-click switches between fit and 200 %
- **Fit to window:** `0` or `Ctrl + 0`
- **Single pages / spreads:** `S`
- **Close:** `Esc`

## Shortcuts in the help

- **Larger / smaller text:** `Ctrl + Plus` / `Ctrl + Minus`, or `Ctrl + Mouse Wheel`
- **Standard text size:** `Ctrl + 0`
- **Search:** `Ctrl + F`; `F3` goes to the next place found
- **Close:** `Esc`

# Preferences

![Preferences: every page is built the same way](24-prefs-1){1=19.5,14.5 2=76,28 3=50,16 4=91,87.5 5=64.5,87.5 6=12,87.5 7=87,2.6}

Open Preferences from the main menu, with the gear in the title bar, or with Ctrl+P. Every page is built the same way; the numbers are those in the picture:

- {1} **Pages:** Library, Appearance, Main window, Playlists, Output, DSD, Resampler, Volume, System, Network, Remote control and Shortcuts.
- {2} **Settings:** Every setting has a short description under its name.
- {3} **Tabs:** Some pages have a row of tabs under their name. The first tab holds what is changed now and then, the others what is set once and then left alone.
- {4} **OK:** Keeps the changes; Cancel (or Esc) drops them.
- {5} **Apply:** Uses the changes at once and keeps Preferences open. What was applied stays, also after Cancel.
- {6} **Reset this page:** Sets the settings of the page in view back to their defaults; nothing changes until OK or Apply. The output device, the library folders, the volume lock and the Last.fm key are kept.
- {7} **Help:** The question mark in the title bar, or F1, opens the help at the page shown.
- **Related settings:** Some pages end with buttons that lead to a neighbouring subject, for example from Output to the Performance tab of the System page.

## 1. Library page

![Preferences: Library](24-prefs-0)

Two tabs: Folders and Cue files.

### Folders tab

- **Library folders:** The folders that make up the music library. The Add folder button adds one; Remove takes one out of the library (the files stay on disk). The folder button beside Remove opens the selected folder in Explorer.
- **Choosing a folder:** In the folder dialog, the arrow at the end of a row opens that folder, and the path above the list leads back. The arrow in front of the path goes one folder up (Backspace), the house to the list of drives (Alt+Home). The Select folder button takes the folder named beside it.
- **Scan now:** Checks the library folders for new, changed or removed files. A cover that was changed in another program also updates the album thumbnail. Folders on a drive that is disconnected or asleep keep their tracks.
- **Repair:** Rebuilds the library from scratch, including all album thumbnails. Try it when tracks are missing or the library looks wrong.
- **Watch the library folders:** New and changed files show up in the library by themselves a few seconds later. Network folders aren't watched; press Rescan (Ctrl+F5) for those.
- **Auto-scan on startup:** Checks the library for changes at every start.

### Cue files tab

![The Cue files tab](24-prefs-0-cue)

- **Read cue files:** An album stored as one music file with a cue file beside it, or with a cue sheet inside a FLAC or APE file, shows as separate tracks. When it's off, such a file is one long track. Changing it reads the library folders again.
- **Code page of cue files:** For cue files that aren't Unicode, as older rips often have. Automatic finds the code page of each file. Choose one when the titles of such cue files show wrong letters; it then applies to all of them. Changing it reads those cue files again.

## 2. Appearance page

![Preferences: Appearance](24-prefs-1)

Two tabs: General and Pane sizes.

### General tab

- **Theme:** Dark, light, or the app setting of Windows.
- **Accent colour:** Used for the selection, the sliders and the highlights.
- **Text size:** The size of the text in all windows.
- **Compact rows:** Lower rows in the playlist and the library tree, so more of them fit on the screen.

### Pane sizes tab

![The Pane sizes tab](24-prefs-1-panetext)

- **Library / playlist text size:** The text size of the two panes. The Text size line in the right-click menus of both panes and in the playlist's View menu changes it too, as do `Ctrl + Plus` and `Ctrl + Minus` for the pane that has the focus.
- **Album tile size:** The size of the album tiles in the library pane: List, Small, Medium or Large. List shows a small cover with the text beside it. Tile size in the right-click menu of a tile changes it too.

## 3. Main window page

![Preferences: Main window](24-prefs-2)

- **Double click:** What double-clicking a library node does: play it at once, or only open or close it. For an album tile the second choice shows the album in the tree.
- **Auto-collapse other nodes (accordion):** Closes the other open folders when one is opened.
- **Artists, Composers, Albums, Genres in the library:** Shows or hides these groups in the library pane. Composers is off at first.
- **Meter:** Off, the peak meter or the spectrum, in the banner and in full screen. The peak meter's top block turns red for a moment when a sample was clipped. When the window is too narrow for the spectrum, the peak meter takes its place.
- **Waveform in the seek bar:** Shows the waveform of the playing track in the seek bar. When it's off, the seek bar is a plain line.
## 4. Playlists page

![Preferences: Playlists](24-prefs-3)

- **Playlists grouping:** The default grouping of the playlists; each playlist can override it in the Playlist Editor.
- **Album header format, Track format:** The fields of the album headers and of the track lines: up to four, one per box, in the order of the line. Each playlist can override them.
- **Keep album headers in view:** While scrolling through an album, its header stays at the top of the playlist.
- **Cursor follows playback:** When a track starts, the selection moves to it and scrolls it into view. This only happens in the playlist that is playing; another playlist being browsed meanwhile stays where it is.

## 5. Output page

![Preferences: Output](24-prefs-4)

- **Output interface:** WASAPI exclusive (every DAC with a Windows driver) or ASIO (the DAC's own ASIO driver).
- **Output device:** The DAC or sound card to play to. If this device is switched off or unplugged, it stays selected: playback stops with a message and never jumps to another device on its own. If the DAC drops out briefly while playing, Aulumic waits up to 20 seconds and then carries on.
- **PCM buffer size:** How much PCM audio is buffered ahead, in milliseconds, over WASAPI and ASIO alike; DSD converted to PCM uses it too. Make it larger against stutters or dropouts. The price: volume and EQ changes are heard a little later.
- **Silence at a new sample rate:** Some DACs need a moment to switch to another sample rate and miss the first note of the next track. With 0.25 s, 0.5 s or 1 s chosen, Aulumic plays that much silence first whenever the sample rate changes, also for the first track after the start. Tracks of the same sample rate still follow each other without a gap. Off is the default.
- **Related settings:** The DSD button opens the DSD page, and Performance opens that tab on the System page (priority, timer and CPU core of the audio thread, which matter when there are dropouts).

## 6. DSD page

![Preferences: DSD](24-prefs-5)

- **Play DSD natively:** Sends DSD to the DAC as DSD: over WASAPI packed as DoP, over ASIO as native DSD when the driver supports it (otherwise as DoP). When it is off, DSD is converted to PCM; with a DSD rate as the resampler's target it goes on to the DAC as DSD of that rate (see PCM to DSD on the Resampler page). A DSD file with more than two channels is always converted, since it is mixed to stereo.
- **DSD low-pass:** Applies a low-pass filter when DSD is converted to PCM.
- **DSD gain:** The level of DSD converted to PCM. `+0.0 dB` keeps the original level; `+6.0 dB` brings DSD closer to the level of FLAC and WAV files. Loud passages can then exceed full scale; Headroom set to Automatic (Volume page) lowers the album just as far as needed.
- **DSD buffer size:** How much DSD audio is buffered ahead when DSD goes to the DAC as DSD (DoP, or native over ASIO). A dropout there is a pop, so it needs more than PCM.

## 7. Resampler page

![Preferences: Resampler](24-prefs-6)

Two tabs: General and Quality and filter.

### General tab

- **Enable PCM resampling:** Resamples PCM audio with the built-in resampler. Turn it off for bit-perfect playback.
- **Target rate for 44.1 kHz / 48 kHz:** The output rate for all files of the 44.1 kHz family (44.1, 88.2, 176.4 kHz ...) and of the 48 kHz family (48, 96, 192 kHz ...). Only whole multiples are offered, and the DSD rates DSD64 to DSD512: with one of those, the music goes to the DAC as DSD (see PCM to DSD below). A file below 44.1 kHz follows the 44.1 kHz setting.
- **Exclude:** Sample rates that are never resampled.
- **Exclude DSD from resampling:** DSD converted to PCM is not resampled afterwards, and not converted to DSD again.

### PCM to DSD

With DSD64, DSD128, DSD256 or DSD512 as the target rate, PCM is resampled to 352.8 kHz and then converted to a 1-bit DSD stream. Over ASIO it goes out as native DSD, over WASAPI as DoP.

- **What it is for:** A DAC that treats DSD differently from PCM then gets all music as DSD. The conversion adds no detail and is never bit-perfect; whether it sounds different depends on the DAC. The figures are in Audio concepts.
- **Level:** PCM at full scale comes out 6 dB below the highest DSD level, as on an SACD. Peaks up to 1.5 dB above PCM full scale reach the DSD stream whole: the converter has room for them. Headroom set to Automatic lowers an album only when its peaks go higher.
- **Volume, ReplayGain and EQ:** Work as for PCM; they are applied before the conversion.
- **Excluded rates:** Sample rates under Exclude stay PCM.
- **DSD files:** With Play DSD natively and Exclude DSD from resampling both off, a DSD file is converted to PCM and on to the DSD rate chosen. The banner then says "DSD to DSD".
- **A rate the DAC refuses:** The next lower DSD rate is tried, then PCM. The status line says so.
- **Processor load:** DSD512 needs more processing power. If the sound stutters, choose a lower rate.

### Quality and filter tab

![The Quality and filter tab](24-prefs-6-filter)

These settings apply while PCM resampling is on.

- **Resample quality:** Higher settings resample more precisely but use more CPU.
- **Upsampling / downsampling phase:** The phase response of the filter. Linear phase keeps all frequencies in time but adds pre-ringing; Minimum phase has no pre-ringing; Intermediate phase is a compromise. See *Audio concepts*.
- **Bandwidth:** Where the high-frequency filter starts. Slow roll-off (91.3%) covers the full range of human hearing with a gentle filter; Medium (95%) and Fast (99%) keep more treble but need a steeper filter.
- **Anti-aliasing:** The strength of the ultrasonic filter. Maximum removes the most above the limit but can add a little pre-ringing; Standard lets a small amount through, far below the music, and has less ringing.

## 8. Volume page

![Preferences: Volume](24-prefs-7)

- **Lock volume to 100%:** Leaves the volume to the DAC or amplifier. This also turns off ReplayGain, a fixed headroom and the soft clipper. At 100 % the output is bit-perfect without the lock too; the lock makes sure it stays there.
- **ReplayGain mode:** Evens out the loudness between tracks. With Track, every song plays at the same loudness; with Album, whole albums do, and the differences between their tracks stay.
- **Headroom:** Room for peaks that would not fit into the output. One setting with two ways:
  - **Automatic:** The default. Lowers the level only where it is needed.
  - **A fixed amount:** From `0.0 dB` to `-6.0 dB`. Lowers everything by that much. It is not applied when the volume is locked to 100 %.
- **Enable soft clipping limiter:** Gently rounds off peaks that would otherwise clip. It isn't needed with Headroom set to Automatic, but helps with a fixed headroom.
- **Tracks at the same time:** Under ReplayGain scan. How many tracks of an album the ReplayGain scanner measures at once. Higher is faster but uses more CPU. The results are the same.

### How automatic headroom works

- **What it does:** Some albums come out above full scale after upsampling (on the way to DSD too), after DSD is converted to PCM, or when more than two channels are mixed to stereo, and would clip. The peaks are measured during playback, and the album is lowered just as far as its highest peak needs. Nothing is clipped or limited.
- **Per album:** All tracks of an album get the same level. The peak is remembered, so the next time the album starts at the right level.
- **Never touched:** Quiet albums and bit-perfect playback.
- **Where it is shown:** The signal path shows what is taken off, for example `Headroom -0.8 dB`.

## 9. System page

![Preferences: System](24-prefs-8)

Two tabs: General and Performance.

### General tab

- **Keep music drives awake during playback:** Stops the drives with the playing music from falling asleep, so the next track starts without a delay.
- **Animations:** Short fades and gliding movements. They are only shown while Animation effects is switched on in the Windows settings. Turn the switch off to have everything change at once.
- **Use the graphics card:** The graphics card draws the lists and other large areas, which keeps scrolling smooth. Turn it off if parts of a window stay black or flicker.

### Backup

- **Back up Aulumic's data daily:** Once a day Aulumic copies what can't be made again into the folder Backups in its Data folder: the ratings and play counts, the playlists, the library, the settings, the EQ profiles, the artist biographies and pictures set by hand, and the copies of tags taken before a repair. A day on which nothing changed gets no new copy, so the last 7 different versions are kept. On by default.
- **Open backup folder:** Shows the backups in Explorer, one folder per day, named after its date.

### Performance tab

![The Performance tab](24-prefs-8-thread)

These settings help Windows give audio playback priority over other tasks. Leave them on unless they cause trouble on older hardware.

- **Optimize CPU core affinity:** Keeps the audio thread off CPU core 0, where Windows handles most interrupts.
- **Enable MMCSS ('Pro Audio' mode):** Registers the audio thread with Windows as a "Pro Audio" task, so it gets priority and is not throttled.
- **Enable high-resolution kernel timer (1 ms):** Sets the Windows timer to 1 ms during playback and stops Windows from slowing the player down to save power. Turn it off to save battery on a laptop.

## 10. Network page

![Preferences: Network](24-prefs-9)

- **Check for updates at start:** Asks GitHub once at every start whether a newer version is available. When there is one, a box offers to open its download page; Skip this version keeps the box away until a later version is released. Off by default.
- **Last.fm API key:** Optional. Without a key Artist Info takes its biographies from Wikipedia; with a key from Last.fm, which knows more artists. Aulumic has no key built in.
  - **Getting one:** Last.fm gives biographies only to keys whose owner has a Pro subscription (paid). With one, create an API account at last.fm/api and paste its "API key" into this field. A key without Pro gets Wikipedia's text.
  - **From a file:** A file `LastFmKey.txt` with a key in it can be put next to `AulumicNS.exe`. While no key is entered here, Aulumic takes the key from that file at start and keeps it, so the file is only needed once.
- **Second language for artist texts:** The language of the article Artist Info shows when there is no English one. Automatic takes it from Windows: its display language, its list of languages, its regional format and then its country. None shows English articles only.

## 11. Remote control page

![Preferences: Remote control](24-prefs-10)

Everything for the remote control: the switch, the address with its QR code, the code for a new device, the devices that were let in and the port. See *Remote control*.

## 12. Shortcuts page

![Preferences: Shortcuts](24-prefs-11)

All keyboard shortcuts at a glance; see also *Keyboard shortcuts*.

# Playlist Manager

The Playlist Manager creates, edits, imports and exports playlists. Open it from the main menu, with the pencil next to the playlist selector, from the playlist's right-click menu, or with Alt+P.

![The Playlist Manager](32-playlist-manager)

## Managing playlists

The list shows all playlists: the Default playlist, the ordinary playlists and the auto-playlists. Select a playlist and use the buttons:

- **New playlist...:** Creates an ordinary playlist, to be filled by hand. (Ctrl+N)
- **New auto-playlist...:** Creates an auto-playlist that fills itself from rules.
- **Edit...:** Changes the name, display settings and, for an auto-playlist, the rules. (F2)
- **Remove:** Deletes the selected playlists. (Del)
- **Import...:** Imports an .m3u or .m3u8 file as a new playlist; its lines can be paths or file:// addresses.
- **Export...:** Saves the selected playlist as an .m3u8 file, to back it up or use it in another player. An auto-playlist is exported with the tracks it contains at that moment.

Double-click a playlist (or press Enter) to show it.

# Playlist Editor

The Playlist Editor opens when a playlist is created or edited.

![The Playlist Editor of a standard playlist](33-playlist-editor){1=84,15.9 2=84,25.8 3=90,43.6 4=90,65.2}

## General settings

- {1} **Playlist name:** The name of the playlist. "Default" is reserved.
- {2} **Grouping:** By album, By folder or Flat list. The choice Use global preferences follows the setting in Preferences > Playlists.
- {3} **Album header format:** The fields of the album headers, up to four, in the order of the line (only when grouped By album). With every box set to (nothing), the playlist uses the format from Preferences.
- {4} **Track format:** The fields of the track lines, chosen the same way.

## Auto-playlist rules

![The Playlist Editor of an auto-playlist](34-autoplaylist-editor){1=84,10.3 2=84,16.8 3=90,28.4 4=90,42.5 5=84,55.6 6=75,62.1 7=84,71.2 8=61.5,80.5}

An auto-playlist has the general settings of every playlist ({1}, {2}, {3} and {4}, see above) and is built from one or more rules; each rule checks one tag.

- {5} **Rules:** A ready-made set of rules, or Custom to set them by hand.
- {6} **Query builder:** Pick the tag, the operator and the value, then click Add.
- {7} **The rules:** The rules of this playlist. Click one to load it into the boxes above it.
- {8} **Remove:** Takes the selected rule out of the list.
- **Rules button:** Opens this help topic.

### Combining rules (AND / OR)

- **AND:** A track must match every rule in the list.
- **OR:** To accept several values for one tag, type `OR` (in capitals) in the value. For example, Genre `Rock OR Jazz` includes tracks of either genre.

### Operators

- **Text:** `IS` (exact match), `<>` (is not), `HAS` (contains), `NOT HAS` (does not contain), `STARTSWITH`.
- **Numbers:** `=`, `<>`, `>`, `<`, `>=`, `<=`.
- **Dates:** `IN LAST`, followed by a number and a unit: `d` (days), `w` (weeks), `m` (months) or `y` (years). For example, `6m` means the last six months.

## Available query tags

### Text tags

- **Title, Artist, Album artist, Album, Genre, Composer, Performer, Comment:** The tags of the track.
- **Codec:** The file format: FLAC, WAV, AIFF, M4A, APE, WMA, AAC, MP3, OGG, OPUS, DSF or DFF.
- **Resolution:** The audio quality as shown in the program, for example "24-bit / 96 kHz".
- **Date:** The release date as stored in the file, usually YYYY or YYYY-MM-DD.
- **File name / File path:** The name of the file and the folder where it is stored. Useful to include or exclude certain drives or folders, for example File path `HAS` "\High-Res Audio\".

### Numeric tags

- **Year:** The release year, for example 1994.
- **Track number:** The position of the track on the album.
- **Rating:** The rating, from 1 to 5.
- **Favourite:** 1 for a favourite, 0 otherwise.
- **Play count:** How often the track was played.
- **Bit depth:** For example 16, 24 or 32.
- **Sample rate:** In Hertz, for example 44100, 96000 or 352800.

### Date tags

- **Date added:** When the track was added to the library. Use it with `IN LAST`, for example `7d`, `2w`, `6m` or `1y`.
- **Last played:** When the track was last played. It works the same way.

# Properties

Properties edits the tags and cover of music files, and shows their technical details and play statistics. Open it from the main menu (Tools), by right-clicking tracks in the library or the playlist, or with Alt+Enter.

![Properties: the Tags tab](35-properties){1=20,60 2=46,9.1 3=69.3,18.9 4=95,15 5=70.5,94}

## File list

{1} The selected tracks. Click a track to edit it, or select several (Shift, Ctrl or Ctrl+A) to edit them together. A dot marks a track with unsaved changes; a track whose tag cannot be read is marked with an exclamation mark and is never changed.

## 1. Tags tab

The tabs {2} switch between the tags and the Inspector.

- {3} **Fields:** Title, Artist, Album artist, Album, Genre, Composer, Year, Track, Disc, Work, Performer and Comment (several lines).
- **Track and Disc:** A number, or the number and the total as *5/12*.
- **Work:** The large piece a track is a part of, such as the symphony whose movement it is. Give all its tracks the same text here (select them together); the playlist then shows them under a heading with that name.
- **Several names:** For Artist, Album artist, Genre, Composer and Performer, separate several entries with a semicolon (;). For a performer, the instrument or role can be put in brackets after the name, such as *Ida Feld (double bass)*; the banner shows it next to the name.
- **Several tracks:** Fields that differ between the selected tracks show Varies; Title and Track show Unique and are edited one track at a time. A value typed in a shared field is applied to all selected tracks. Only the changed fields are written.
- {4} **Cover:** The Load button chooses an image file, Search the web looks for the cover online, and Remove takes the cover out of the selected files. An image file can also be dropped on the window or pasted with Ctrl+V.
- {5} **Save:** Writes the changes in the background, so the music plays on. Cancel (or Esc) drops them.
- **Open folder:** Shows the selected file in Explorer; also in the right-click menu of the file list.
- **Damaged tag:** A WAV, MP3, DSF or DFF file whose tag is damaged isn't saved, because everything after the damage would be lost. A Repair tag button next to Cancel shows what can be recovered and asks first; Save then writes the repaired tag. A copy of the old tag is kept in the folder `TagBackups` of the data folder.
- **Undo repair:** For a single file whose tag was repaired, an Undo repair button takes its place. Save then puts the old tag back exactly as it was; tag changes made since the repair are lost.

## 2. Inspector tab

![Properties: the Inspector tab](36-properties-inspector)

The Inspector shows the technical details of the files.

- **One track:** The audio format, the file (size, location, date added), the play statistics and every tag exactly as it is stored in the file.
- **Several tracks:** A summary: the number of tracks, their total time and size, the formats, the folders, album artist, album, year and genre, how many have ReplayGain, and the play statistics. Where the tracks differ, the most frequent values are listed with their counts.

# Tag consistency

Tag consistency lists what may need a look in the tags of a part of the library.

![Tag consistency](49-tag-consistency)

Open it for a selection with Tools > Check tag consistency in the right-click menu of the library, the tiles or the playlist, or for everything with Main menu > Tools > Check tag consistency of the library.

- **The basics:** Tracks without an album, an artist, a title (only the file name) or a track number.
- **An album that disagrees with itself:** Several album names in one folder; several album artists or years in one album; a track number twice; a gap in the track numbers.
- **Composer:** An album where no track has a composer, or only some of them.
- **Names:** Composers with the same surname that are written in more than one way, side by side with the number of tracks of each: *Johann Sebastian Bach (311) | J. S. Bach (48)*. For artists and genres: names that are the same once capitals, accents, spaces and punctuation are left out, such as *Dvorak* and *Dvořák*.
- **Not every line is a mistake:** A gap can be an album of which only some tracks are there, and two composers can share a surname.
- **Filter:** The box at the top right shows the findings of one kind, with the number of each.
- **Order:** Click a column heading to sort by it, and again to reverse; Sort by in the right-click menu does the same.
- **Open in Properties:** Double-click a line (or press Enter) to open its files in Properties, where they are changed and saved as usual. Several lines can be selected with Ctrl or Shift and opened together.
- **Open folder:** Shows the folder of the selected line in Explorer; also in the right-click menu.
- **Check again:** Reads the same part of the library anew.

# EQ

The EQ window changes the sound with the 5-band EQ or the parametric EQ. Open it with Ctrl+T or the sliders icon next to the speaker icon.

![The EQ window with the 5-band EQ](46-tone-control){1=6,10.1 2=36,17 3=71.3,36.7 4=78,46.5 5=2,55.3 6=80,60.3 7=6,80}

- {1} **What plays:** Off, 5-band EQ or Parametric EQ; only one of the two works at a time. Off takes both out of the signal path, so playback stays bit-perfect, and the window then shows the last choice greyed. The choice belongs to the output device named at the right and comes back whenever that device is chosen.
- {2} **Presets:** Shows the 5-band EQ's preset in use: its name, "Flat" when all bands are at 0 dB, or "Custom" for a setting that isn't saved. Click it to choose a preset or Flat, or to save, rename or delete a preset.
- {3} **The curve:** Shows what the five bands do together, from 20 Hz to 20 kHz, with a numbered point for each band (see Points on the curve).
- {4} **Level line:** A boost raises the peaks of the music. With Headroom set to Automatic (Preferences > Volume), the level is lowered just enough to keep them from clipping, and this line says by how much: "Level lowered by 1.4 dB to avoid clipping".
- {5} **Frequency:** The centre frequency of each band.
- {6} **Width:** How wide a middle band works around its frequency; click the word under the frequency to change it: Narrow (about one octave), Normal (about two) or Wide (about three). Bass and treble have no width.
- {7} **Gain:** Up to ±10.0 dB per band; 0 dB leaves a band out. Scroll the mouse wheel over a slider, or use the arrow keys when it has the focus.

The 5-band EQ has five bands (bass, low mid, mid, high mid and treble), each with its own frequency and gain. Bass and treble raise or lower everything below or above their frequency; the three middle bands work around theirs.

When a DSD file goes out as DSD, the EQ and the volume control don't apply. They do apply to music converted to DSD (Preferences > Resampler).

## Parametric EQ

![The parametric EQ](58-equalizer){1=36,17 2=68.5,17 3=95,17 4=71.3,36.7 5=26.5,60.4 6=29.5,88.7 7=95.5,88.7}

The parametric EQ has up to 20 filters for each channel, for example to correct a pair of headphones or a room. It reads the profile files of Equalizer APO, AutoEq, Room EQ Wizard (REW) and the tools that write the same form (see Profile files).

- {1} **Profile:** The profile in use. Click it to choose another one, or to import, export, make, duplicate, rename or delete a profile. A profile file can also be dropped on the window. Restore imported version puts an imported profile back as it was in its file.
- {2} **Crossfeed:** For headphones: a little of each channel goes to the other, softer and without the highest frequencies, as it does from a pair of speakers. Recordings with instruments far to the left or right then sound less extreme. Off, Light, Medium or Strong. It belongs to the profile, so it plays only while that profile plays, and the arrow next to the sliders icon names it, for example "EQ: Sundara, crossfeed medium".
- {3} **Preamp:** Lowers the level before the filters, to make room for a boost.
- {4} **The curve:** What the filters do together. With left and right apart, the right channel is a second, thinner line, and each line is marked L or R.
- {5} **Filters:** One row per filter: on or off, the type (peak, low shelf, high shelf, low-pass, high-pass or notch), the frequency, the gain and the Q, which says how narrow the filter is (a higher Q is narrower). Type a value, or step it with the arrow keys or the mouse wheel; Ctrl gives larger steps for the gain and finer ones for the frequency and the Q. The bin deletes a filter.
- {6} **Add filter:** Adds a peak at 1 kHz and 0 dB, which does nothing until its gain is set.
- {7} **Left and right separately:** Gives each channel its own filters; Left and Right beside it choose the channel the table shows. The profile menu then has Import for the left channel and Import for the right channel, for a room correction that comes as one file for each speaker; the lower of the two preamps is used for both. When it's turned off again, both channels take the left channel's filters.

Every change is saved to the profile at once and heard straight away.

## Profile files

A profile is a plain text file in the form Equalizer APO reads: one line for the preamp and one for each filter, such as

`Preamp: -6.2 dB`

`Filter 1: ON PK Fc 105 Hz Gain 6.5 dB Q 0.70`

`Filter 2: ON HSC Fc 10000 Hz Gain -2.5 dB Q 0.70`

- **Where to find one:** AutoEq (autoeq.app, or the AutoEq project on GitHub) has profiles for thousands of headphones and in-ears; take the parametric file for Equalizer APO, the one whose name ends in ParametricEQ. The graph sites built on squig.link export the same text from their equalizer panel. Room EQ Wizard (REW) exports its filters as such a text file: Export filter settings as text, with the equaliser set to Generic. Settings published only as a list of values, as oratory1990's are, can be typed into the table.
- **Filter types:** PK (peak; also PEQ, Modal and PA), LSC and HSC (low and high shelf), LS and HS (shelves set by their corner frequency), LP or LPQ (low-pass), HP or HPQ (high-pass) and NO (notch). A shelf may give a slope in dB instead of a Q, and a peak a width in octaves (BW Oct) or in sixtieths of an octave (BW/60); these become a Q, as in Equalizer APO.
- **Left and right:** A line `Channel: L` or `Channel: R` gives the filters after it to that channel alone, `Channel: all` to both.
- **Numbers:** A frequency in Hz or kHz, a gain in dB. A decimal comma is read as a point, so files from PCs set to another language work too.
- **Crossfeed:** Saved as the comment line `# Aulumic crossfeed: medium`. Other programs pass it over as they pass over any comment, so the file still works there.
- **Passed over:** Comments (lines that start with #), empty lines, Device lines, the header lines of a room correction's export and its unused filters (the type None). A filter marked OFF is kept, switched off.
- **Not applied:** All-pass filters (AP) and Delay lines change the phase or the timing, not the level. The rest of the file is imported, and a message names the lines that were left out.
- **Refused:** A filter type that isn't in the list (a band-pass, a first-order filter, raw coefficients), more than 20 filters for a channel, and what the parametric EQ can't hold: GraphicEQ, Convolution, Include, Copy, Stage, If and Eval. Files that aren't such a text are refused too: coefficient lists for a DSP box, REW's own .req files, impulse responses. A message names the line and the reason. AutoEq's GraphicEQ files are refused for this reason; its ParametricEQ file of the same headphone works.
- **Name:** An imported profile takes the file's name, without the ending ParametricEQ. The file itself is kept as it was, so Restore imported version can put the profile back.
- **Export:** Writes the profile in the same form, with a decimal point in every number, so Equalizer APO and other programs read it as it is. A profile with left and right apart gets its two Channel lines.

## Points on the curve

Each band of the 5-band EQ and each filter of the parametric EQ that is switched on has a numbered point on the curve: the bands are numbered from the left, the filters as their rows in the table.

- **Drag:** Left and right change the frequency, up and down the gain. A band moves to the nearest of its frequencies and in steps of 0.5 dB (Ctrl: 0.1 dB). Hold Shift to change only the gain.
- **Mouse wheel:** Over a point, the wheel makes a filter narrower (up) or wider (down), Ctrl in smaller steps, and steps a middle band through Narrow, Normal and Wide.
- **Double-click:** Puts the point back to 0 dB.
- **Values:** The point under the pointer shows its values beside it.

A low-pass, high-pass or notch filter has no gain: its point sits on the curve and moves only left and right. The points can be dragged with a finger too; the sliders and the table do the same with the keyboard.

## Quick choice

In the main window, the arrow next to the sliders icon, a right-click on the sliders icon and Main menu > Playback > EQ all show the same menu: Off, 5-band EQ, the parametric EQ's profiles and Compare with off.

- **Compare with off:** Switches the 5-band EQ or the parametric EQ off, so the difference can be heard. Ctrl+Shift+T, or the same entry, switches it on again; choosing anything else from the menu ends the comparison.

# ReplayGain scanner

The ReplayGain scanner measures the loudness of music files with the built-in EBU R128 meter, so tracks and albums play at a similar level. Open it from the main menu (Tools > Calculate ReplayGain for the library), or right-click items in the library or the playlist and choose Tools > Calculate ReplayGain.

## The scanning process

![The ReplayGain scanner at work](37-replaygain-scan){1=34.4,36.3 2=34.4,53.2 3=42,63.3 4=64.4,81 5=85.9,81}

Before it starts, the scanner asks whether to scan only the files without ReplayGain values, or all of them. The scan reads all the audio, so a large library or DSD albums can take a while; Tracks at the same time in Preferences > Volume lets it measure several tracks of an album at the same time. A file with more than two channels is measured as the stereo mix that is played.

While it runs, the window shows the album being scanned and how far it is {1}, the track being measured {2} and the place in the whole job {3}.

- {4} **Hide:** Hides the window while the scan continues. The status line shows the progress; click it to show the window again.
- {5} **Stop:** Stops the scan after the current track.

What counts as an album:

- **Albums:** Always scanned complete, so the album gain is right. An album is the tracks of one folder with the same album and album artist; tracks without an album artist tag go by folder and album alone.
- **Tracks without an album tag:** These don't count as an album: each is measured on its own and gets a track gain only. In Album mode such a track plays with its track gain.

## Scan results

![The results of a scan](38-replaygain-results)

Each file is listed with its track gain and peak, its album gain and peak (empty for a track without an album tag), or the reason it could not be measured (for example a disconnected drive, a moved file or a damaged file). Click Save all to write the results to the files, in the background; until then nothing changes. Cancel drops the results. Right-click a row for Open folder.

# Virtual Folders

Sometimes an album belongs in more than one place: under the composer and under the orchestra, for example. A Virtual Folder lets albums appear in another library folder without copying or moving any files.

![The Virtual Folder editor](39-virtual-folder)

## What is a Virtual Folder?

A Virtual Folder is a small link file (`.aullink`) inside a library folder that shows the contents of one or more other folders. It opens right inside the library tree, as if the music were stored there.

## Creating and managing Virtual Folders

Right-click a folder in the library and choose Create Virtual Folder, or right-click a Virtual Folder and choose Edit Virtual Folder or Remove Virtual Folder.

- **Name:** The name in the library tree.
- **Auto-find term:** The name or word to search for; press Enter to run Auto-find at once. Several searches in a row combine several artists or composers. If left empty, Auto-find uses the name.
- **Search in:** Artist / performer, Composer, Album / title, Comment / genre and Folder name.
- **Auto-find:** Searches the library for folders whose tracks match every word; accents are ignored. Tracks in disc sub folders (such as `CD1`) are added as their album folder.
- **Add folder...:** Choose a folder by hand, or drag folders from Windows Explorer into the list.
- **Open folder:** Shows the selected folder in Explorer.
- **Remove:** Removes the selected folders from the list (Del). The folders themselves are not changed.

## Common use cases

- **Composer and performer:** For an orchestra folder, run Auto-find with the orchestra's name: every album where the orchestra is credited (as Artist, Album artist or Performer) is linked into it.
- **Own collections:** For a collection such as "Late Night Favourites", create a Virtual Folder and link the albums with Auto-find or by dragging folders. The albums stay where they are and also appear in the collection.

A folder counts with the Virtual Folders inside it: playing or adding that folder takes the linked albums along, and its album tiles show them.

# Cover Art Viewer

The Cover Art Viewer shows an album's cover at full size. To open it, click the cover or the album title in the banner, or the cover in an album header of the playlist. From the keyboard: Now playing in the main menu, or Cover Art Viewer in the playlist's right-click menu.

![The Cover Art Viewer](40-cover-viewer)

The cover is shown as large as the window allows. If the album folder holds more images (a back cover, booklet scans in a *Scans* folder), click, right-click, scroll the mouse wheel or use the arrow keys to step through them; Home and End go to the first and the last. The embedded cover comes first, unless the folder has its own front cover.

# Artist Info

Artist Info shows a biography and a picture of an artist. To open it, click an artist, performer or composer in the banner.

![Artist Info](41-artist-info)

- **Sources:** MusicBrainz and Wikidata find the artist, the text comes from Wikipedia (or Last.fm), the picture from Wikimedia Commons. The artist's name is sent to these services, and for an artist who shares a name, a few of their album titles. What comes back is kept in the Data folder, so it's there at once next time.
- **Biography:** The introduction of the artist's English Wikipedia article; without one, the article in the second language set in Preferences > Network; without either, a one-line description from Wikidata. With the API key of a Last.fm Pro account the text is Last.fm's. The line under the text names the source; a click on it opens that page.
- **Picture:** The line under a downloaded picture names who made it and its licence; a click on it opens the picture's page. A picture of one's own has no such line.

- **Edit (F2):** Edit the biography; it is saved automatically.
- **Picture (Ctrl+O):** Choose a picture, drop an image file on the window, or paste one with Ctrl+V. Remove (Del) deletes it. Right-click the picture for these and for Copy picture (Ctrl+Shift+C), which puts it on the clipboard for other programs.
- **Search the web:** Opens a web search for the artist (and starts editing, so text can be pasted).
- **Refresh (F5):** Reloads the information from the online sources. A chosen picture and an edited biography are kept; to get the online version back, remove the picture or empty the biography, then press F5.

![Editing the biography](42-artist-info)

# Booklet Viewer

When the playing album has a PDF booklet (in its folder, in a sub folder such as *Scans* or *Artwork*, or in the album folder above a *CD1* / *Disc 2* folder), the Booklet icon appears in the banner. Click it to read the booklet in the built-in viewer.

![The Booklet Viewer showing two pages side by side](45-booklet)

- **Single / Spread:** One page at a time, or two facing pages like an open booklet (the cover alone first).
- **Zoom:** The minus, fit and plus buttons, the `+` and `-` keys (also with Ctrl; `0` or `Ctrl + 0` fits the page), Ctrl with the mouse wheel, or a double-click. Drag the page or use the mouse wheel to move around when zoomed in.
- **Other booklets:** When the album has more than one PDF, the button on the left switches between them.
- **Open with the PDF program of Windows:** The folder button on the right.
- **Open folder:** Right-click the page.

# Audio concepts

![The Signal Path shows what happens to the audio](44-signal-path)

## Playback and formats

- **Bit-perfect:** The audio reaches the DAC exactly as it is stored in the file, without any change.
- **PCM (pulse code modulation):** The basis of almost all digital audio, including CD, WAV and FLAC. PCM stores the sound wave as a series of measurements (samples). The sample rate is how many samples are taken per second (for example 44.1 kHz); the bit depth is how precise each sample is (for example 16 or 24 bits).
- **FLAC, Apple Lossless (ALAC), Monkey's Audio (APE) and WMA Lossless:** All four make files smaller without losing anything: when played, every sample is exactly the original, bit for bit, whatever compression level the file was made with. WAV and AIFF store the same audio uncompressed.
- **MP3, AAC, Ogg Vorbis and Opus (lossy):** A lossy format makes files much smaller by leaving out sound that is hard to hear; it can't be brought back. Such a file has no bit depth of its own: it's decoded to 24 bit, and what the decoder gives reaches the DAC unchanged. The Signal Path names it as a lossy source.
- **DSD (Direct Stream Digital):** A 1-bit format, used for SACD (DSF and DFF files). DSD can be sent unchanged to a DAC that supports it; volume control and processing such as ReplayGain are then not applied. If the DAC doesn't support DSD, turn off Play DSD natively; DSD is then converted to PCM during playback.
- **DoP (DSD over PCM):** DoP packs the unchanged DSD data into 24-bit PCM frames, so connections that only handle PCM can carry it. The DAC unpacks it and plays it as native DSD, without any loss.
- **Native DSD (ASIO):** Over ASIO, a driver that supports DSD receives the DSD data directly, without DoP packing.

## Processing and resampling

- **Resampling:** Upsampling (for example from 44.1 kHz to 176.4 kHz) moves most of the filtering from the DAC to the PC: the DAC still filters, but at a higher rate, where its filter has less to do. Whether that sounds better depends on the DAC. Downsampling is needed when a file has a higher rate than the DAC supports.
- **Filter phase:** Resampling needs a digital filter, and this filter affects the timing of the frequencies.
  - **Linear phase:** All frequencies stay exactly in time, but a very short "pre-ringing" can occur just before a sharp sound.
  - **Minimum phase:** No pre-ringing; the ringing moves to just after the sound, where it is usually considered less audible.
  - **Intermediate phase:** Halfway between the two.
- **Downmix:** A file with more than two channels is mixed to stereo: the front channels at full level, the centre and the surround channels 3 dB lower into their side, and the subwoofer channel left out.
- **Crossfeed:** Through speakers, each ear hears both channels: its own, and the other one a little softer and without the highest frequencies. Through headphones, each ear hears only its own channel. Crossfeed gives each channel a share of the other, so headphones sound more like speakers. Sound in the middle is left unchanged. The three strengths follow widely used headphone settings: 650 Hz with the other channel 9.5 dB lower (Light), and 700 Hz with 6 dB (Medium) or 4.5 dB (Strong).
- **PCM to DSD:** DSD has one bit per sample at a very high rate. The converter (a delta-sigma modulator) moves the error of that one bit out of the audible range to the frequencies above it, where the DAC filters it away; a higher DSD rate leaves more room for that. The stream holds the same music as the PCM it was made from: nothing is added, and the output is never bit-perfect.

## Volume and dynamics

- **64-bit floating-point volume:** Volume and all other PCM processing are calculated in 64-bit floating point and dithered at the end, so the calculation itself adds no audible error. A digital volume control still uses fewer of the DAC's bits the further it is turned down; for the last bit of resolution, lock the volume and use the DAC or amplifier.
- **ReplayGain and clipping:** Albums are mastered at very different levels. ReplayGain adjusts the playback level, so the volume doesn't have to be changed all the time. Raising a quiet track can push peaks above 0 dBFS, which causes clipping; the peak stored with the ReplayGain values and the Headroom setting prevent this.
- **Inter-sample peaks and headroom:** Digital audio stores samples, but what is heard is the smooth wave through them, and between two samples that wave can be higher than both. After resampling such peaks may not fit into the output and would be clipped. Headroom set to Automatic lowers the level of such an album by exactly the missing amount, usually a fraction of a dB.

## System performance

- **MMCSS (Multimedia Class Scheduler Service):** A Windows service that gives registered audio threads priority. The audio thread is registered as a "Pro Audio" task (Preferences > System), also while the window is minimized.
- **Power throttling:** Windows slows down programs whose window is minimized or hidden. With the High-resolution kernel timer option on, the player asks to be left out of that.

## What the processing adds

- **Decoding:** FLAC, Apple Lossless, Monkey's Audio, WMA Lossless, WAV and AIFF give exactly the samples that were stored. The MP3 and AAC decoders agree with a widely used one to -114 dB or better. The Vorbis decoder gives the samples of the reference decoder to within the last of 24 bits, and the Opus decoder passes the official test files of the format.
- **Rounding:** Once, at the end, with dither, and only when a stage changed the samples.
- **Resampler:** Measured with test tones, images and aliasing stay below -154 dB with the default quality (High). With Ultra high they stay below -203 dB for what the player does, a conversion up within a rate family; between the rate families, intermediate and minimum phase come to -188 and -198 dB. The level in the pass band is right to within 0.0012 dB.
- **DSD to PCM:** What the conversion folds back into the audible range lies below -165 dBFS, measured on recordings.
- **PCM to DSD:** The converter's noise between 20 Hz and 20 kHz lies at -118 dB for DSD64, at -168 dB for DSD128 and below -200 dB for DSD256 and DSD512, relative to PCM at full scale. For comparison, 16-bit audio has its noise at -98 dB and 24-bit audio at -146 dB. No harmonics and no idle tones rise above that noise.
- **5-band EQ:** The error of its filters lies below -230 dBFS. For comparison, the last bit of a 32-bit DAC is at -186 dBFS.
- **Automatic headroom:** Lowers the level; never clips and never limits.

# Configuring bit-perfect playback

![Preferences: Output](24-prefs-4)

Out of the box the output is bit-perfect as long as the volume is at 100 %. To make sure it stays that way:

- **Lock the volume:** In Preferences > Volume, turn on Lock volume to 100%, so it can't be turned down by accident.
- **ReplayGain off:** Keep ReplayGain turned off, so the level of the tracks is not changed.
- **Resampling off:** Keep PCM resampling turned off.
- **EQ off:** Keep the EQ at Off (Ctrl+T), so neither the 5-band EQ nor the parametric EQ is in the signal path.
- **DSD natively:** Keep Play DSD natively turned on, so DSF and DFF files reach the DAC as DSD.
- **Two channels:** A file with more than two channels is mixed to stereo, so it is never bit-perfect.

> The Signal path badge in the banner is green when the DAC receives the samples unchanged. Click it to see which stage changes the signal when it's amber.

# Log files & troubleshooting

Aulumic keeps a log of each session: library scans, playback errors, files that couldn't be saved and the like.

![The log window](22-log)

- **Show log:** Main menu > Tools > Show log... (or Ctrl+L).
- **How much is shown:** The box above the list chooses between All (detailed), Normal, Warnings and errors, and Errors only. All (detailed) adds measurements: how well the buffer kept up for every stream, pauses, and how long the start and saving the library took. Copy copies the lines shown; a saved log always holds every line.
- **Saved log:** At every exit the log of that session is saved as `AulumicNSLog.txt` in the Data folder, replacing the one before. A session in which errors were logged also keeps its own copy, `AulumicNSLog_errors_<date>_<time>.txt`; the last 10 of these are kept. Please include them when reporting a problem.
- **Dropouts:** If the music cuts out for a moment, the Signal Path shows a Dropouts line with their number, and the log has a line "Dropout at about m:ss in the track". A larger buffer size (Preferences > Output for PCM, Preferences > DSD for DSD sent as DSD) helps. If the log shows no dropout, the cause lies outside Aulumic: the driver, USB or the DAC.
- **A file that won't play:** The message says why. The usual cases: an HE-AAC file, a compressed AIFF file, a DFF file with DST compression, an APE file that is very old, 32 bit or has more than two channels, a WMA file that isn't WMA Lossless or is copy-protected, an Ogg file with FLAC or Speex inside, or a damaged file.
- **Black or flickering areas in a window:** Turn off the setting Use the graphics card (Preferences > System), and please report the graphics card and its driver version.
- **Debug Play Queue (Ctrl+D):** The tracks in the order they will play, also with shuffle on. A triangle marks the playing track and the next sign the track that follows. Useful when reporting a problem.
- **ShutdownTraceLog.txt:** Only written next to the program when an error occurs while it closes. Please include it and the log when reporting a problem.
- **HangReport_<date>.txt:** Written next to the program when the window stops responding for 5 seconds. If it stays frozen, end it in the Task Manager; the report is already written. Please include it when reporting a freeze.

# Data and settings

![Aulumic in the light theme](04-light-small-banner)

Everything lives in a Data folder next to the program: the library, the play statistics (ratings, play counts, favourites), the playlists, the parametric EQ's profiles, the peaks remembered by the automatic headroom, the artist information, the settings (`AulumicNS.ini`) and the daily backups (see Backups). Album thumbnails are kept in a Cache folder. If the program folder can't be written to (for example in *Program Files*), `%APPDATA%\AulumicNS` is used instead.

**Library update:** After a new version that keeps more about each track, Aulumic asks at start whether to update the library. This reads the tags of all music files once and can take a while; music can go on playing. With No, the question comes again at the next start.

The library and the playlists are saved at once after every change, so a crash or a power cut loses nothing. To move to another computer, copy the program together with its Data folder. To remove it, delete the program file with its Data and Cache folders. Nothing is installed anywhere else, and music files are only ever changed when tags or ReplayGain values are saved.

## Backups

With the setting Back up Aulumic's data daily on (Preferences > System), a minute after the start Aulumic checks whether today has a backup, and if not, copies its data into `Backups\<date>` in the Data folder. It runs in the background and needs a few seconds. Every copy is checked before it counts: a damaged file is never copied, so it can't push the good older backups out. When something goes wrong, the status line says so and the log names the file and the reason; nothing older is removed, and it's tried again later.

- **What a backup holds:** The state from the start of that day, so everything up to the end of the session before.
- **Putting a backup back:** Close Aulumic, open the backup folder of the day to go back to, and copy what it holds into the Data folder, replacing the files there. A single file can be put back the same way, for example `Playlists\playlists.adb` with `playlists.jnl` for the playlists, or `Library\stats.adb` with `stats.jnl` for the ratings and play counts.
- **Another disk:** The backups lie on the same disk as the data. They help after a damaged file, a mistake or a bad update, not when the disk itself fails; a copy of the whole Data folder elsewhere covers that.

# System requirements

![Aulumic in the light theme](04-light-small-banner)

## Minimum requirements

- **Operating system:** Windows 10 or Windows 11 (64-bit).
- **Graphics:** Any graphics card with a Windows 10 driver.
- **Processor (CPU):** Any 64-bit (x86-64) dual-core processor. Resampling at the highest quality, DSD-to-PCM conversion at high rates and PCM to DSD at DSD512 need more processing power.
- **Memory (RAM):** 4 GB.
- **Screen resolution:** 1280 x 720.

## Recommended specifications

- **Processor (CPU):** Intel Core i5 / AMD Ryzen 5 or better.
- **Memory (RAM):** 8 GB or more, for large libraries and playlists.
- **Screen resolution:** 1920 x 1080 or higher. 4K displays and every Windows scaling are supported.
- **Audio hardware:** A DAC or sound card with a Windows driver (WASAPI Exclusive Mode) or an ASIO driver.

# Acknowledgements

![Aulumic in the light theme](04-light-small-banner)

**Aulumic Music Player:** Copyright © 2026 Andy.

Aulumic is free software: it may be used, shared and changed under the terms of the GNU General Public License, version 3. It comes without any warranty. The source code is on GitHub.

Developed with Lazarus and Free Pascal (FPC). The FLAC and Apple Lossless decoders, the resampler, the EBU R128 loudness meter and the user interface are Aulumic's own code; the Monkey's Audio decoder follows the Monkey's Audio SDK, the MP3 decoder minimp3 (public domain), the AAC decoder FAAD2, the Vorbis decoder the Vorbis specification with stb_vorbis and libvorbis, the Opus decoder libopus, and the WMA Lossless decoder FFmpeg (the notices are on the Licences tab of the About window); the interface is drawn with Direct2D and DirectWrite, and PDF booklets are shown with the PDF engine of Windows.

## Third-party acknowledgements

- **Tag reading and writing (AulumicTag, a fork of OvoTag):** Copyright © 2011 Marco Caselli. Distributed under a modified LGPL (GNU Library General Public License with a linking exception), the same licence structure as the Lazarus Component Library (LCL).
- **Artist information:** Artists found through MusicBrainz and Wikidata (both CC0); texts from Wikipedia (CC BY-SA 4.0) or Last.fm; pictures from Wikimedia Commons under the licence named under each picture. Subject to the terms of these services.
- **ASIO:** ASIO is a trademark and software of Steinberg Media Technologies GmbH.

*The screenshots in this help show a made-up demo library: the artists, albums and covers do not exist.*
