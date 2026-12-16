{
  AulumicTag - modified for Aulumic by Andy, 2026.
  AulumicTag is a fork of OvoTag (C) 2011 Marco Caselli; see README.md.
  Changes:
    Registers the DSF and the DFF (DSDIFF) reader.
    Only the readers of the formats the program plays are compiled in: FLAC,
    WAV, AIFF, M4A, APE, MP3, AAC, Ogg (Vorbis and Opus), WMA, DSF and DFF. file_m4a, file_ape, file_ogg, file_wma,
    file_mp3 and file_aac are readers written for this program.
}

unit RegisterAllReader;

{$mode objfpc}{$H+}

interface

uses
  file_Dummy, file_flac, file_dsf, file_dff, file_Wave, file_aiff, file_m4a, file_ape, file_mp3, file_aac, file_ogg, file_wma;

implementation

end.

