# Third-party notices

Aulumic (AulumicNS) and Aulumic Converter are Copyright © 2026 André Lubke and licensed under the GNU General Public License, version 3. Its full text comes with the programs as `LICENSE.txt` (in the source: `LICENSE`). The source code is at https://github.com/AndyLubke/AulumicNS

Both programs contain or use the following work of others.

## AulumicTag (a fork of OvoTag)

- What: reading and writing the tags of music files (in the source: `src\tags`).
- Copyright © 2011 Marco Caselli (OvoTag); changes for Aulumic © 2026 André Lubke.
- Licence: GNU Library General Public License, version 2 or later, with the linking exception known as the "FPC modified LGPL". The full texts come with the program in the folder `Licences` (in the source: `src\tags\COPYING.LGPL.txt` and `src\tags\COPYING.modifiedLGPL.txt`; `src\tags\README.md` lists the changes).
- Source of the original: https://github.com/varianus/ovotag

In the source, the comment at the top of these units still carries the GNU General Public License text of OvoPlayer, the player the library was taken out of. That is so in the original repository too; its README and the two COPYING files state the modified LGPL. The headers are left as they are.

## ID3v1 genre list (from h0td0g)

- What: the list of genre names of older MP3 tags (in the source: `src\tags\id3v1genres.pas`, which came with OvoTag).
- Copyright © 2003-2008 George Poulios.
- Licence: GNU General Public License, version 2 or later (the notice is at the top of that file). Aulumic uses it under version 3.

## minimp3

- What: the MP3 decoder, written in Pascal after minimp3; its tables are taken over (in the source: `src\audio\ALDecMp3.pas` and `src\audio\ALDecMp3Tables.inc`).
- By lieff; dedicated to the public domain (CC0 1.0 Universal).
- https://github.com/lieff/minimp3

## FAAD2

- What: the AAC decoder, written in Pascal after FAAD2 (Freeware Advanced Audio Decoder 2). Only its part for AAC Low Complexity is taken over; its tables are used as they are (in the source: `src\audio\ALDecAac.pas` and `src\audio\ALDecAacHuff.inc`).
- Copyright © 2003-2005 M. Bakker, Nero AG.
- Licence: GNU General Public License, version 2 or later. Aulumic uses it under version 3.
- Code from FAAD2 is copyright (c) Nero AG, www.nero.com
- https://github.com/knik0/faad2

## Monkey's Audio

- What: the decoder of Monkey's Audio files (.ape), written in Pascal after the Monkey's Audio SDK (in the source: `src\audio\ALDecApe.pas` and `src\audio\ALReaderAPE.pas`).
- Copyright 2000-2027 Matthew T. Ashland. All rights reserved.
- Licence: 3-clause BSD, as follows.
- https://www.monkeysaudio.com/

> Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:
>
> 1) Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
> 2) Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
> 3) Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

## Lazarus Component Library (LCL) and the Free Pascal run-time library

- What: the libraries the program is built with. They are linked into the program file and are not part of Aulumic's source.
- Licence: GNU Library General Public License with a linking exception (modified LGPL).
- https://www.lazarus-ide.org/ and https://www.freepascal.org/

## ASIO

ASIO is a trademark and software of Steinberg Media Technologies GmbH.

Aulumic talks to ASIO drivers through interface declarations written in Pascal (in the source: `src\audio\ALOutputAsio.pas`). The ASIO SDK is available from Steinberg under a dual licence: a proprietary agreement or the GNU General Public License, version 3. Aulumic is published under the GPLv3.

## Online services

Artist Info shows biographies and pictures from Last.fm, Wikipedia and TheAudioDB, subject to the terms of these services. The artist's name is sent to them. No API key is built into the program: the Last.fm key is the user's own.

## Windows components

The program uses Direct2D, DirectWrite, the Windows Imaging Component, WASAPI, Windows Sockets, the CryptoAPI and the PDF engine of Windows (Windows.Data.Pdf) through the interfaces of the operating system. Nothing of them is distributed with Aulumic.

QR Code is a registered trademark of DENSO WAVE INCORPORATED.
