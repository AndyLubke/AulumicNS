# Overview

Aulumic Converter converts music files into FLAC, WAV, AIFF, DSF or APE (Monkey's Audio). The original files are never touched; the new files go next to them or to another place.

- **Add files:** Click Add files or Add folder, or drop files and folders on the window. A folder is read with all its sub folders.
- **Files it reads:** FLAC (.flac), WAV (.wav), AIFF (.aiff, .aif, .aifc), Apple Lossless and AAC (.m4a), raw AAC (.aac), MP3 (.mp3), Ogg Vorbis (.ogg, .oga), Opus (.opus, and inside .ogg and .oga files), Monkey's Audio (.ape), WMA Lossless (.wma) and DSD (.dsf, .dff). A cue file (.cue) adds the music files it names. Other files are left out of the list.
- **Choose a format:** Pick the format and the place for the new files in the column beside the list. The line at the bottom of the window says what Start will make of the list and where the new files go.
- **Start:** Click Start. While files are being converted, the button turns into Cancel.
- **The line at the bottom:** Says what Start will make of the list. When new files of the same format would land next to their originals, it says that they get "(2)" in their names: an original is never replaced.
- **Light or dark:** The sun or moon button in the title bar switches between the light and the dark look. The choice is kept for the next start.

# The list

The list shows what is going to be converted.

- **Format, Bit depth, Sample rate:** What each file is now. The two values appear a moment after a file is added.
- **State:** How far each file is: Waiting, a percentage, Done, Left (a new file with that name was already there), Failed or Cancelled.
- **Albums:** Files that follow each other in one folder get a row above them with the album's name and the number of tracks. "One stream" means the tracks are converted together (see Albums). While a job runs, the album row shows how far the whole album is.
- **More about a file:** Click a file to see its channels, length, size and tags in the line under the list. Click an album row to see its tracks, length and format, and how they're converted.
- **Remove and Clear:** Take files off the list. A selected album row takes all its tracks with it. The files themselves stay where they are.
- **Lossy files:** An MP3, AAC, Vorbis or Opus file can be converted too. The new file is lossless, but it holds the sound of the original, so it doesn't sound better.
- **Files that can't be read:** An HE-AAC file, a WMA file that isn't WMA Lossless, or an APE file made before Monkey's Audio 3.99 gets the state Failed, and the report says why. No new file is made.
- **Cue sheets:** A file with a cue sheet is listed track by track, and every track becomes a file of its own.

# Format tab

- **Convert to:** Pick FLAC (.flac), APE (.ape), WAV (.wav), AIFF (.aiff) or DSF (.dsf); each choice says what kind of file it makes. Only the options that fit that format are shown.
- **Lossless:** FLAC and APE make files smaller without losing anything. Played back, a converted file gives exactly the samples of the original, bit for bit, at every compression level; the level only changes the file size and the time it takes. WAV and AIFF hold the same samples uncompressed.
- **Sample rate and Bit depth:** Same as original file keeps the values of the original. FLAC and APE hold 16 or 24 bit, so a 32-bit file becomes 24 bit; WAV and AIFF also hold 32 bit.
- **FLAC compression:** FLAC only. A higher level gives smaller files but takes longer. Every level is lossless.
- **APE compression:** APE only. Fast, Normal, High or Extra high: a higher level gives smaller files but takes longer to make and to play. Every level is lossless. An APE file has one or two channels, so files with more are mixed to stereo.
- **DSD rate:** DSF only. The first choice keeps the rate of a DSD original; every other file becomes DSD64.
- **Save the new files:** In the same folder as the original, all in one folder, or in a sub folder next to the original, whose name can be changed. With one folder, the sub folders of the originals are repeated below it.

# Options tab

- **Prevent clipping:** A file or album that would clip is made again, a little quieter. While that runs, the list shows pass 2 of 2 and the line at the bottom says by how much; the report says it too.
- **Copy tags and pictures:** Takes over the tags and the cover.
- **Mix more channels to stereo:** Files with more than two channels are mixed down to stereo. When this is off, they keep their channels as long as nothing is resampled.
- **Level of DSD files as PCM:** The volume of a DSD file once it is PCM. +6 dB is the usual level.
- **If a file with the new name exists:** Skip this file, replace the existing file, or add a number to the new name. The original files are never replaced; a new file that would take an original's name gets a number instead.
- **Resampler quality:** Applies when the sample rate changes. Ultra high is the standard; it takes hardly more time than the lower settings.
- **Processor cores:** Each core converts one file, or one album as one stream. More is faster, but the PC is busier.

# Albums

Tracks that follow each other in one folder are converted together when the sample rate changes or DSD is involved. That way the music runs through the track borders without a gap, as on the album. Such an album is converted on one core, one track after the other. The list shows the tracks in turn, and the line at the bottom says on how many cores files are being converted.

# The report

When a job ends, a report lists every file: done, left, or failed with the reason.

- **Save:** Writes the report as a text file.
- **Open folder:** Opens the folder of the new files. When they lie in several folders, it opens the folder of the first one.
- **Another file:** Right-click a file or an album in the list and choose Open folder of the new file (or files).

# From Aulumic

The Tools menus of Aulumic offer Convert to another format. It sends the selected tracks to the converter. A converter window that is open and not busy takes them into its list; otherwise a new window opens. A converter window opened from Aulumic takes Aulumic's look: light or dark, and its accent colour.