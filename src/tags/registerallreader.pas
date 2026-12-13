{
  AulumicTag - modified for Aulumic by Andy, 2026.
  AulumicTag is a fork of OvoTag (C) 2011 Marco Caselli; see README.md.
  Changes:
    Registers the DSF and the DFF (DSDIFF) reader.
    Only the readers of the formats the program plays are compiled in: FLAC,
    WAV, AIFF, M4A, APE, MP3, AAC, Ogg (Vorbis and Opus), DSF and DFF. The readers of the fork for other
    formats (file_mp4, file_opus, file_wma, file_monkey) are still in this folder and are not compiled in;
    file_m4a, file_ape and file_ogg are readers written for this program.
}

unit RegisterAllReader;

{$mode objfpc}{$H+}

interface

uses
  file_Dummy, file_flac, file_dsf, file_dff, file_Wave, file_aiff, file_m4a, file_ape, file_mp3, file_aac, file_ogg;

implementation

end.

