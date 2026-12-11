# Overview

Aulumic Converter turns music files into FLAC, WAV, AIFF or DSF. The original files are never touched; the new files go next to them or to another place.

- **Add files:** Click Add files or Add folder, or drop files and folders on the window. A folder is read with all its sub folders.
- **Files it reads:** FLAC, WAV, AIFF, Apple Lossless, AAC (in M4A and AAC files), MP3, Monkey's Audio and DSD (DSF and DFF). A cue file adds the music files it names. Other files are left out of the list.
- **Choose a format:** Pick the format and the place for the new files in the column beside the list.
- **Start:** Click Start. While files are being converted, the button turns into Cancel.

# The list

The list shows what is going to be converted.

- **Format, Bit depth, Sample rate:** What each file is now. The two values appear a moment after a file is added.
- **State:** How far each file is: Waiting, a percentage, Done, Left (a new file with that name was already there), Failed or Cancelled.
- **More about a file:** Click a file to see its channels, length, size and tags in the line under the list.
- **Remove and Clear:** Take files off the list. The files themselves stay where they are.
- **Lossy files:** An MP3 or AAC file can be converted too. The new file is lossless, but it holds the sound of the original, so it doesn't sound better.
- **Files that can't be read:** An HE-AAC file, or an APE file made before Monkey's Audio 3.99, gets the state Failed, and the report says why. No new file is made.
- **Cue sheets:** A file with a cue sheet is listed track by track, and every track becomes a file of its own.

# Format tab

- **Convert to:** Pick FLAC, WAV, AIFF or DSF. Only the options that fit that format are shown.
- **Sample rate and Bit depth:** As the file keeps the values of the original. FLAC holds 16 or 24 bit; WAV and AIFF also 32 bit.
- **Compression:** FLAC only. A higher level gives smaller files but takes longer. The sound is the same at every level.
- **DSD rate:** DSF only. As the file keeps the rate of a DSD original; every other file becomes DSD64.
- **Save to:** Beside each file, in a sub folder beside each file (the name can be changed), or in one folder. With one folder, the sub folders of the originals are repeated below it.

# Options tab

- **Prevent clipping:** A file that would clip is made again, a little quieter. The report says by how much.
- **Copy tags and pictures:** Takes over the tags and the cover.
- **Mix more channels to stereo:** Files with more than two channels are mixed down to stereo. When this is off, they keep their channels as long as nothing is resampled.
- **Level of DSD files as PCM:** The volume of a DSD file once it is PCM. +6 dB is the usual level.
- **When the new file is there:** Leave it, replace it, or give the new one a number. A file of the list is never replaced; a new file that would take its name gets a number instead.
- **Resampler quality:** Applies when the sample rate changes.
- **Files converted at the same time:** More is faster, but the PC is busier.

# Albums

Tracks that follow each other in one folder are converted together when the sample rate changes or DSD is involved. That way the music runs through the track borders without a gap, as on the album.

# The report

When a job ends, a report lists every file: done, left, or failed with the reason.

- **Save:** Writes the report as a text file.
- **Open folder:** Opens the folder of the new files. When they lie in several folders, it opens the folder of the first one.
- **Another file:** Right-click a file in the list and choose Open folder of the new file.

# From Aulumic

The Tools menus of Aulumic offer Convert to another format. It sends the selected tracks to the converter. A converter window that is open and not busy takes them into its list; otherwise a new window opens.