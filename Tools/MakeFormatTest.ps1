# ==============================================================================
#  AulumicNS tools - MakeFormatTest.ps1
#
#  Builds the folder of format test files: every format the program plays, in
#  every sample rate, bit depth and channel layout, each file with a channel
#  check that can be heard:
#
#    second 0: one beep in channel 1 (front left)
#    second 1: two beeps in channel 2 (front right)
#    second 2: three beeps in channel 3 ...     (one second per channel)
#    then two seconds of all channels together
#
#  Every channel has its own pitch; the LFE channel is a low 80 Hz.
#
#  PCM (WAV, AIFF, ALAC, FLAC) is made by ffmpeg, DSD (DSF, DFF) by the audio simulator
#  (Monkey's Audio by its own library, where lib\MonkeysAudio is there),
#  (AudioSim dsdtest: stereo at DSD64 .. DSD512, the layouts with more channels
#  at DSD64). A new format: one more entry in $Formats.
#
#  Lossy formats (MP3, AAC, Ogg Vorbis, Opus) are made by ffmpeg too, from
#  $Lossy: mono and stereo in every sample rate the format has, at two or three
#  bit rates; Ogg Vorbis and Opus also in the layouts with more channels.
#
#  The folder Layouts holds WAV and AIFF files in the channel layouts beside
#  the usual ones ($OddLayouts): there the file itself says what its channels
#  are, and the count alone would name them wrongly.
#
#    Tools\MakeFormatTest.ps1 [-Out <folder>] [-Check] [-CopyTo <folder>] [-Only <format>]
#
#  -Check   decodes every file with the engine (AudioSim bench) and lists the
#           ones that fail
#  -CopyTo  copies the finished set there; files that are already there and are not
#           part of the set (own music added for a test) are left alone
#  -Only    makes (checks, copies) the folder of one format only, e.g. MP3, and
#           leaves the rest of the set as it is
#
#  ffmpeg is not part of the project: -Ffmpeg names ffmpeg.exe (default: the
#  copy under lib\ffmpeg). The set is not published.
# ==============================================================================
param(
  [string]$Out = '',
  [string]$Ffmpeg = '',
  [string]$CopyTo = '',
  [string]$Only = '',
  [switch]$Check
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if ($Out -eq '') { $Out = Join-Path $Root 'lib\FormatTest' }
if ($Ffmpeg -eq '') {
  $found = Get-ChildItem (Join-Path $Root 'lib\ffmpeg') -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { $Ffmpeg = $found.FullName }
}
if (($Ffmpeg -eq '') -or -not (Test-Path -LiteralPath $Ffmpeg)) { throw 'ffmpeg.exe not found: pass -Ffmpeg <path>' }
$Sim = Join-Path $Root 'Tools\AudioSim\bin\AudioSim-Release.exe'
if (-not (Test-Path -LiteralPath $Sim)) { throw 'AudioSim-Release.exe not found: build Tools\AudioSim\AudioSim.lpi in Release mode' }

$Inv = [Globalization.CultureInfo]::InvariantCulture

# ---- what is made ------------------------------------------------------------

# name (also the folder), ffmpeg's layout name, the pitch of every channel in
# the order the file stores them
$Layouts = @(
  @{ Name = 'mono';         Ff = 'mono';   Freq = @('440') },
  @{ Name = 'stereo';       Ff = 'stereo'; Freq = @('440', '554.37') },
  @{ Name = '3.0';          Ff = '3.0';    Freq = @('440', '554.37', '659.26') },
  @{ Name = 'quadraphonic'; Ff = 'quad';   Freq = @('440', '554.37', '880', '1108.73') },
  @{ Name = '5.0';          Ff = '5.0';    Freq = @('440', '554.37', '659.26', '880', '1108.73') },
  @{ Name = '5.1';          Ff = '5.1';    Freq = @('440', '554.37', '659.26', '80', '880', '1108.73') },
  @{ Name = '6.1';          Ff = '6.1';    Freq = @('440', '554.37', '659.26', '80', '987.77', '1318.51', '1760') },
  @{ Name = '7.1';          Ff = '7.1';    Freq = @('440', '554.37', '659.26', '80', '880', '1108.73', '1318.51', '1760') }
)

# Layouts whose channels are not those of the usual layout with as many
# channels: ffmpeg's layout name and the channels in the order of the file
$OddLayouts = @(
  @{ Name = '2.1';          Ff = '2.1';         Ch = 'FL', 'FR', 'LFE' },
  @{ Name = '3.1';          Ff = '3.1';         Ch = 'FL', 'FR', 'FC', 'LFE' },
  @{ Name = '4.0';          Ff = '4.0';         Ch = 'FL', 'FR', 'FC', 'BC' },
  @{ Name = '5.0 side';     Ff = '5.0(side)';   Ch = 'FL', 'FR', 'FC', 'SL', 'SR' },
  @{ Name = '5.1 side';     Ff = '5.1(side)';   Ch = 'FL', 'FR', 'FC', 'LFE', 'SL', 'SR' },
  @{ Name = '6.0';          Ff = '6.0';         Ch = 'FL', 'FR', 'FC', 'BC', 'SL', 'SR' },
  @{ Name = 'hexagonal';    Ff = 'hexagonal';   Ch = 'FL', 'FR', 'FC', 'BL', 'BR', 'BC' },
  @{ Name = '6.1 back';     Ff = '6.1(back)';   Ch = 'FL', 'FR', 'FC', 'LFE', 'BL', 'BR', 'BC' },
  @{ Name = '7.0';          Ff = '7.0';         Ch = 'FL', 'FR', 'FC', 'BL', 'BR', 'SL', 'SR' },
  @{ Name = '7.1 wide';     Ff = '7.1(wide)';   Ch = 'FL', 'FR', 'FC', 'LFE', 'BL', 'BR', 'FLC', 'FRC' },
  @{ Name = 'octagonal';    Ff = 'octagonal';   Ch = 'FL', 'FR', 'FC', 'BL', 'BR', 'BC', 'SL', 'SR' }
)
# the pitch of a channel by its name
$ChannelFreq = @{ FL = '440'; FR = '554.37'; FC = '659.26'; LFE = '80'; BL = '880'; BR = '1108.73'
                  SL = '1318.51'; SR = '1760'; BC = '987.77'; FLC = '1174.66'; FRC = '1396.91' }

$AllRates   = 44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000
$MultiRates = 44100, 96000, 192000

# Ext, the highest rate the format takes, its bit depths, and the encoder
# arguments per bit depth
$Formats = @(
  @{ Name = 'WAV';  Ext = 'wav';  MaxRate = 768000; Bits = 16, 24, 32
     Args = @{ 16 = @('-c:a', 'pcm_s16le'); 24 = @('-c:a', 'pcm_s24le'); 32 = @('-c:a', 'pcm_s32le') } },
  @{ Name = 'AIFF'; Ext = 'aiff'; MaxRate = 768000; Bits = 16, 24, 32
     Args = @{ 16 = @('-c:a', 'pcm_s16be', '-write_id3v2', '1'); 24 = @('-c:a', 'pcm_s24be', '-write_id3v2', '1')
               32 = @('-c:a', 'pcm_s32be', '-write_id3v2', '1') } },
  @{ Name = 'ALAC'; Ext = 'm4a'; MaxRate = 384000; Bits = 16, 24
     Args = @{ 16 = @('-c:a', 'alac', '-sample_fmt', 's16p'); 24 = @('-c:a', 'alac', '-sample_fmt', 's32p') } },
  @{ Name = 'FLAC'; Ext = 'flac'; MaxRate = 384000; Bits = 16, 24
     Args = @{ 16 = @('-c:a', 'flac', '-sample_fmt', 's16')
               24 = @('-c:a', 'flac', '-sample_fmt', 's32', '-bits_per_raw_sample', '24') } }
)

# Lossy formats: Ext, the encoder, and per group of sample rates the variants
# (the name in the file name and the encoder arguments). MP3: MPEG-1, MPEG-2
# and MPEG-2.5 each have their own sample rates and highest bit rate.
$Lossy = @(
  @{ Name = 'MP3'; Ext = 'mp3'; Codec = @('-c:a', 'libmp3lame', '-id3v2_version', '3')
     Groups = @(
       @{ Rates = 32000, 44100, 48000
          Variants = @( @{ Name = '128k'; Args = @('-b:a', '128k') }, @{ Name = '320k'; Args = @('-b:a', '320k') },
                        @{ Name = 'VBR'; Args = @('-q:a', '2') } ) },
       @{ Rates = 16000, 22050, 24000
          Variants = @( @{ Name = '64k'; Args = @('-b:a', '64k') }, @{ Name = '160k'; Args = @('-b:a', '160k') },
                        @{ Name = 'VBR'; Args = @('-q:a', '4') } ) },
       @{ Rates = 8000, 11025, 12000
          Variants = @( @{ Name = '32k'; Args = @('-b:a', '32k') }, @{ Name = '64k'; Args = @('-b:a', '64k') },
                        @{ Name = 'VBR'; Args = @('-q:a', '6') } ) }
     ) },
  # AAC-LC in an MP4 file, and as a row of frames with a header each
  @{ Name = 'AAC'; Ext = 'm4a'; Codec = @('-c:a', 'aac')
     Groups = @(
       @{ Rates = 44100, 48000, 88200, 96000
          Variants = @( @{ Name = '128k'; Args = @('-b:a', '128k') }, @{ Name = '256k'; Args = @('-b:a', '256k') } ) },
       @{ Rates = 16000, 22050, 24000, 32000
          Variants = @( @{ Name = '64k'; Args = @('-b:a', '64k') }, @{ Name = '128k'; Args = @('-b:a', '128k') } ) },
       @{ Rates = 8000, 11025, 12000
          Variants = @( @{ Name = '32k'; Args = @('-b:a', '32k') }, @{ Name = '48k'; Args = @('-b:a', '48k') } ) }
     ) },
  @{ Name = 'AAC raw'; Ext = 'aac'; Codec = @('-c:a', 'aac')
     Groups = @(
       @{ Rates = 22050, 44100, 48000
          Variants = @( @{ Name = '128k'; Args = @('-b:a', '128k') } ) }
     ) },
  # Ogg Vorbis: every layout up to 7.1 at the two usual rates (MaxCh), mono
  # and stereo at the others
  @{ Name = 'Ogg Vorbis'; Ext = 'ogg'; Codec = @('-c:a', 'libvorbis')
     Groups = @(
       @{ Rates = 44100, 48000; MaxCh = 8
          Variants = @( @{ Name = 'q0'; Args = @('-q:a', '0') }, @{ Name = 'q5'; Args = @('-q:a', '5') },
                        @{ Name = 'q10'; Args = @('-q:a', '10') } ) },
       @{ Rates = 8000, 11025, 16000, 22050, 32000, 96000, 192000
          Variants = @( @{ Name = 'q5'; Args = @('-q:a', '5') } ) }
     ) },
  # Opus: the encoder takes five rates and every file plays at 48 kHz. Every
  # layout up to 7.1 with the music codec; mono and stereo also at speech
  # settings, which bring in the speech codec and the two together
  @{ Name = 'Opus'; Ext = 'opus'; Codec = @('-c:a', 'libopus')
     Groups = @(
       @{ Rates = @(48000); MaxCh = 8
          Variants = @( @{ Name = '64k'; Args = @('-b:a', '64k') }, @{ Name = '160k'; Args = @('-b:a', '160k') },
                        @{ Name = '256k'; Args = @('-b:a', '256k') } ) },
       @{ Rates = @(48000)
          Variants = @( @{ Name = 'speech 12k'; Args = @('-application', 'voip', '-b:a', '12k') },
                        @{ Name = 'speech 32k'; Args = @('-application', 'voip', '-b:a', '32k') } ) },
       @{ Rates = 8000, 12000, 16000, 24000
          Variants = @( @{ Name = '48k'; Args = @('-b:a', '48k') },
                        @{ Name = 'speech 16k'; Args = @('-application', 'voip', '-b:a', '16k') } ) }
     ) }
)

# ---- helpers -------------------------------------------------------------------

function Get-RateText([int]$Rate) {
  ($Rate / 1000.0).ToString('0.###', $Inv)
}

# the channel check as an ffmpeg source: one expression per channel
function Get-CheckSource($Layout, [int]$Rate) {
  $n = $Layout.Freq.Count
  $ex = for ($i = 0; $i -lt $n; $i++) {
    "0.25*sin(2*PI*$($Layout.Freq[$i])*t)*(between(t,$i,$i+0.999)*lt(mod(t-$i,0.12),0.07)*lt(floor((t-$i)/0.12),$($i + 1))+gte(t,$n))"
  }
  "aevalsrc=exprs='" + ($ex -join '|') + "':s=${Rate}:d=$($n + 2):c=$($Layout.Ff)"
}

# ---- PCM ---------------------------------------------------------------------

if ($Only -ne '') {
  # one format: its folder alone is made again
  $known = @($Formats | ForEach-Object { $_.Name }) + @($Lossy | ForEach-Object { $_.Name }) + @('Cue', 'WAV RF64', 'Layouts', 'APE', 'WMA Lossless')
  if ($known -notcontains $Only) { throw "-Only: no such format '$Only' ($($known -join ', '))" }
  $one = Join-Path $Out $Only
  if (Test-Path -LiteralPath $one) { Remove-Item -LiteralPath $one -Recurse -Force -Confirm:$false }
} elseif (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Recurse -Force -Confirm:$false }
New-Item -ItemType Directory -Force $Out | Out-Null

$made = 0
$failed = New-Object System.Collections.Generic.List[string]
foreach ($fmt in $Formats) {
  if (($Only -ne '') -and ($fmt.Name -ne $Only)) { continue }
  foreach ($lay in $Layouts) {
    $dir = Join-Path $Out (Join-Path $fmt.Name $lay.Name)
    New-Item -ItemType Directory -Force $dir | Out-Null
    if ($lay.Freq.Count -le 2) { $rates = $AllRates } else { $rates = $MultiRates }
    $track = 0
    foreach ($rate in $rates) {
      if ($rate -gt $fmt.MaxRate) { continue }
      foreach ($bits in $fmt.Bits) {
        $track++
        $what = "$($fmt.Name) $bits/$(Get-RateText $rate) $($lay.Name)"
        $file = Join-Path $dir ("{0:00} {1} {2}-{3} {4}.{5}" -f $track, $fmt.Name, $bits, (Get-RateText $rate), $lay.Name, $fmt.Ext)
        $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-CheckSource $lay $rate)) +
             $fmt.Args[$bits] +
             @('-metadata', "title=$what", '-metadata', "album=Format test - $($fmt.Name) $($lay.Name)",
               '-metadata', 'artist=Aulumic format test', '-metadata', "track=$track", $file)
        & $Ffmpeg @a
        if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $what") } else { $made++ }
      }
    }
  }
}

# ---- lossy formats ---------------------------------------------------------------

foreach ($fmt in $Lossy) {
  if (($Only -ne '') -and ($fmt.Name -ne $Only)) { continue }
  $fmtMax = 2
  foreach ($grp in $fmt.Groups) { if ($grp.MaxCh -gt $fmtMax) { $fmtMax = $grp.MaxCh } }
  foreach ($lay in ($Layouts | Where-Object { $_.Freq.Count -le $fmtMax })) {
    $dir = Join-Path $Out (Join-Path $fmt.Name $lay.Name)
    New-Item -ItemType Directory -Force $dir | Out-Null
    $track = 0
    foreach ($grp in $fmt.Groups) {
      # a group without MaxCh is made for mono and stereo only
      $grpMax = 2
      if ($grp.MaxCh -gt 2) { $grpMax = $grp.MaxCh }
      if ($lay.Freq.Count -gt $grpMax) { continue }
      foreach ($rate in ($grp.Rates | Sort-Object)) {
        foreach ($var in $grp.Variants) {
          $track++
          $what = "$($fmt.Name) $($var.Name) $(Get-RateText $rate) kHz $($lay.Name)"
          $file = Join-Path $dir ("{0:00} {1} {2}-{3} {4}.{5}" -f $track, $fmt.Name, $var.Name, (Get-RateText $rate), $lay.Name, $fmt.Ext)
          $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-CheckSource $lay $rate)) +
               $fmt.Codec + $var.Args +
               @('-metadata', "title=$what", '-metadata', "album=Format test - $($fmt.Name) $($lay.Name)",
                 '-metadata', 'artist=Aulumic format test', '-metadata', "track=$track", $file)
          & $Ffmpeg @a
          if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $what") } else { $made++ }
        }
      }
    }
  }
}

# ---- Monkey's Audio --------------------------------------------------------------
# ffmpeg reads Monkey's Audio files but cannot write them: the files are
# compressed by the official library (the SDK's MACDll64.dll, called by
# lib\MonkeysAudio\tool\MakeApe.exe) from WAV files made here, and tagged by
# ApeTag.exe. One and two channels, 16 and 24 bit, the five compression levels
# in turn. Without those tools the folder is left out.

if (($Only -eq '') -or ($Only -eq 'APE')) {
  $apeDir  = Join-Path $Root 'lib\MonkeysAudio'
  $apeMake = Join-Path $apeDir 'tool\MakeApe.exe'
  $apeTag  = Join-Path $apeDir 'tool\ApeTag.exe'
  $apeDll  = Join-Path $apeDir 'sdk\Shared\64\MACDll64.dll'
  if (-not ((Test-Path -LiteralPath $apeMake) -and (Test-Path -LiteralPath $apeTag) -and (Test-Path -LiteralPath $apeDll))) {
    "APE: left out (lib\MonkeysAudio with the Monkey's Audio SDK and its two tools is not there)"
  } else {
    $levels = 1000, 2000, 3000, 4000, 5000
    $levelNames = @{ 1000 = 'fast'; 2000 = 'normal'; 3000 = 'high'; 4000 = 'extra high'; 5000 = 'insane' }
    $turn = 0
    foreach ($lay in ($Layouts | Where-Object { $_.Freq.Count -le 2 })) {
      $dir = Join-Path $Out (Join-Path 'APE' $lay.Name)
      New-Item -ItemType Directory -Force $dir | Out-Null
      $track = 0
      foreach ($rate in $AllRates) {
        if ($rate -gt 384000) { continue }
        foreach ($bits in 16, 24) {
          $track++
          $level = $levels[$turn % $levels.Count]; $turn++
          $what = "APE $bits/$(Get-RateText $rate) $($lay.Name) ($($levelNames[$level]))"
          $file = Join-Path $dir ("{0:00} APE {1}-{2} {3}.ape" -f $track, $bits, (Get-RateText $rate), $lay.Name)
          $wav = Join-Path $dir 'source.wav'
          & $Ffmpeg -hide_banner -loglevel error -y -f lavfi -i (Get-CheckSource $lay $rate) -c:a "pcm_s${bits}le" $wav
          if (Test-Path -LiteralPath $wav) {
            & $apeMake $apeDll $wav $file $level | Out-Null
            Remove-Item -LiteralPath $wav -Force -Confirm:$false
          }
          if (Test-Path -LiteralPath $file) {
            & $apeTag $file "TITLE=$what" "ALBUM=Format test - APE $($lay.Name)" 'ARTIST=Aulumic format test' "TRACKNUMBER=$track" | Out-Null
          }
          if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $what") } else { $made++ }
        }
      }
    }
  }
}
# ---- WMA Lossless ----------------------------------------------------------------
# ffmpeg reads WMA Lossless but cannot write it: the files are made by
# Windows' own encoder (lib\WmaRefs\tool\MakeWma.exe) from WAV files made
# here, and tagged by WmaTag.exe. The encoder offers lossless only for stereo
# at 44.1 kHz in 16 and 24 bit and at 48, 88.2 and 96 kHz in 24 bit, and for
# 5.1 at 48, 88.2 and 96 kHz in 24 bit. Without those tools the folder is
# left out.

if (($Only -eq '') -or ($Only -eq 'WMA Lossless')) {
  $wmaMake = Join-Path $Root 'lib\WmaRefs\tool\MakeWma.exe'
  $wmaTag  = Join-Path $Root 'lib\WmaRefs\tool\WmaTag.exe'
  if (-not ((Test-Path -LiteralPath $wmaMake) -and (Test-Path -LiteralPath $wmaTag))) {
    "WMA Lossless: left out (lib\WmaRefs with its two tools is not there)"
  } else {
    $wmaKinds = @(
      @{ Layout = 'stereo'; Rate = 44100; Bits = 16 }, @{ Layout = 'stereo'; Rate = 44100; Bits = 24 },
      @{ Layout = 'stereo'; Rate = 48000; Bits = 24 }, @{ Layout = 'stereo'; Rate = 88200; Bits = 24 },
      @{ Layout = 'stereo'; Rate = 96000; Bits = 24 },
      @{ Layout = '5.1'; Rate = 48000; Bits = 24 }, @{ Layout = '5.1'; Rate = 88200; Bits = 24 },
      @{ Layout = '5.1'; Rate = 96000; Bits = 24 })
    foreach ($layName in 'stereo', '5.1') {
      $lay = $Layouts | Where-Object { $_.Name -eq $layName }
      $dir = Join-Path $Out (Join-Path 'WMA Lossless' $layName)
      New-Item -ItemType Directory -Force $dir | Out-Null
      $track = 0
      foreach ($kind in ($wmaKinds | Where-Object { $_.Layout -eq $layName })) {
        $track++
        $rate = $kind.Rate; $bits = $kind.Bits
        $what = "WMA Lossless $bits/$(Get-RateText $rate) $layName"
        $file = Join-Path $dir ("{0:00} WMA Lossless {1}-{2} {3}.wma" -f $track, $bits, (Get-RateText $rate), $layName)
        $wav = Join-Path $dir 'source.wav'
        $plain = Join-Path $dir 'plain.wma'
        & $Ffmpeg -hide_banner -loglevel error -y -f lavfi -i (Get-CheckSource $lay $rate) -c:a "pcm_s${bits}le" $wav
        if (Test-Path -LiteralPath $wav) {
          & $wmaMake $wav $plain | Out-Null
          Remove-Item -LiteralPath $wav -Force -Confirm:$false
        }
        if (Test-Path -LiteralPath $plain) {
          & $wmaTag $plain $file "TITLE=$what" "ALBUM=Format test - WMA Lossless $layName" 'ARTIST=Aulumic format test' "TRACKNUMBER=$track" | Out-Null
          Remove-Item -LiteralPath $plain -Force -Confirm:$false
        }
        if (Test-Path -LiteralPath $file) { $made++ } else { $failed.Add("not made: $what") }
      }
    }
  }
}
# ---- cue files -------------------------------------------------------------------
# One folder per case; what the library must show is in the README. A music
# file that holds a whole album is tagged "WHOLE FILE": seeing that title in
# the library means the cue file was not used where it should have been.

# an album in one file: every track is four seconds - as many beeps as its
# number, each track a little higher
function Get-AlbumSource([int]$Tracks) {
  $e = "0.25*sin(2*PI*440*(1+0.25*floor(t/4))*t)*lt(mod(t,4),2)*lt(mod(mod(t,4),0.12),0.07)*lt(floor(mod(t,4)/0.12),floor(t/4)+1)"
  "aevalsrc=exprs='$e|$e':s=44100:d=$($Tracks * 4):c=stereo"
}
function New-CueText([string]$Album, [string[]]$Files, [int[]]$TracksPerFile, [string[]]$Titles, [switch]$Pauses, [switch]$OneFilePerTrack) {
  $sb = New-Object Text.StringBuilder
  [void]$sb.AppendLine('REM GENRE "Test"'); [void]$sb.AppendLine('REM DATE 2026')
  [void]$sb.AppendLine('PERFORMER "Aulumic format test"'); [void]$sb.AppendLine("TITLE `"$Album`"")
  $nr = 0
  for ($f = 0; $f -lt $Files.Count; $f++) {
    [void]$sb.AppendLine("FILE `"$($Files[$f])`" WAVE")
    for ($t = 0; $t -lt $TracksPerFile[$f]; $t++) {
      $nr++
      [void]$sb.AppendLine(("  TRACK {0:00} AUDIO" -f $nr))
      [void]$sb.AppendLine("    TITLE `"$($Titles[$nr - 1])`"")
      if ($OneFilePerTrack) { $sec = 0 } else { $sec = $t * 4 }
      if ($Pauses -and ($t -gt 0)) { [void]$sb.AppendLine(("    INDEX 00 {0:00}:{1:00}:00" -f [int][Math]::Floor(($sec - 1) / 60), (($sec - 1) % 60))) }
      [void]$sb.AppendLine(("    INDEX 01 {0:00}:{1:00}:00" -f [int][Math]::Floor($sec / 60), ($sec % 60)))
    }
  }
  $sb.ToString()
}
function New-AlbumFile([string]$File, [int]$Tracks, [string[]]$Codec) {
  $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-AlbumSource $Tracks)) + $Codec +
       @('-metadata', 'title=WHOLE FILE - must not show as a track', '-metadata', 'album=WHOLE FILE',
         '-metadata', 'artist=Aulumic format test', $File)
  & $Ffmpeg @a
  if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $File)) { $failed.Add("not made: $File") } else { $script:made++ }
}
function Set-CueFile([string]$File, [string]$Text, [int]$CodePage = 65001) {
  if ($CodePage -eq 65001) { [IO.File]::WriteAllText($File, $Text, (New-Object Text.UTF8Encoding $false)) }
  else { [IO.File]::WriteAllBytes($File, [Text.Encoding]::GetEncoding($CodePage).GetBytes($Text)) }
}

if (($Only -eq '') -or ($Only -eq 'Cue')) {
  $flac = @('-c:a', 'flac', '-sample_fmt', 's16')
  $five = @('One beep', 'Two beeps', 'Three beeps', 'Four beeps', 'Five beeps')
  $cue = Join-Path $Out 'Cue'

  $d = Join-Path $cue '1 Image and cue'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.flac') 5 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 1 - image and cue' @('Album.flac') @(5) $five)

  $d = Join-Path $cue '2 Cue names wav, file is flac'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.flac') 5 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 2 - cue names a wav file' @('Album.wav') @(5) $five)

  # three files that are tracks already, and the cue file of their rip
  $d = Join-Path $cue '3 Cue with one file per track'; New-Item -ItemType Directory -Force $d | Out-Null
  for ($i = 1; $i -le 3; $i++) {
    $file = Join-Path $d ("{0:00} - Track {0}.flac" -f $i)
    $e = "0.25*sin(2*PI*$(440 + 110 * $i)*t)*lt(t,2)*lt(mod(t,0.12),0.07)*lt(floor(t/0.12),$i)"
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "aevalsrc=exprs='$e|$e':s=44100:d=4:c=stereo") + $flac +
         @('-metadata', "title=Track $i (from the file's own tags)", '-metadata', 'album=Cue test 3 - one file per track',
           '-metadata', 'artist=Aulumic format test', '-metadata', "track=$i", $file)
    & $Ffmpeg @a
    if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $file") } else { $made++ }
  }
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 3 - FROM THE CUE, must not show' @('01 - Track 1.wav', '02 - Track 2.wav', '03 - Track 3.wav') @(1, 1, 1) @('FROM THE CUE 1', 'FROM THE CUE 2', 'FROM THE CUE 3') -OneFilePerTrack)

  $d = Join-Path $cue '4 Two cues for one file'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.flac') 5 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 4 - two cues for one file' @('Album.flac') @(5) $five)
  Set-CueFile (Join-Path $d 'A second sheet.cue') (New-CueText 'Cue test 4 - THE WRONG CUE, must not show' @('Album.flac') @(5) @('WRONG 1', 'WRONG 2', 'WRONG 3', 'WRONG 4', 'WRONG 5'))

  $d = Join-Path $cue '5 Cue without its file'; New-Item -ItemType Directory -Force $d | Out-Null
  $file = Join-Path $d '01 - A single track.flac'
  $e = "0.25*sin(2*PI*660*t)*lt(t,2)*lt(mod(t,0.12),0.07)*lt(floor(t/0.12),1)"
  $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', "aevalsrc=exprs='$e|$e':s=44100:d=4:c=stereo") + $flac +
       @('-metadata', 'title=A single track', '-metadata', 'album=Cue test 5 - cue without its file',
         '-metadata', 'artist=Aulumic format test', '-metadata', 'track=1', $file)
  & $Ffmpeg @a
  if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $file") } else { $made++ }
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 5 - FROM THE CUE, must not show' @('A file that is not here.flac') @(5) $five)

  $d = Join-Path $cue '6 Double album in one cue'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Disc 1.flac') 3 $flac
  New-AlbumFile (Join-Path $d 'Disc 2.flac') 2 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 6 - double album' @('Disc 1.flac', 'Disc 2.flac') @(3, 2) @('Disc 1: one beep', 'Disc 1: two beeps', 'Disc 1: three beeps', 'Disc 2: one beep', 'Disc 2: two beeps'))

  # written in the Western code page of Windows, not in UTF-8
  $d = Join-Path $cue '7 Cue not in UTF-8'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.flac') 3 $flac
  $acc = @(("Caf" + [char]0xE9 + " (one beep)"), ("Gar" + [char]0xE7 + "on (two beeps)"), ("Stra" + [char]0xDF + "e (three beeps)"))
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 7 - not in UTF-8' @('Album.flac') @(3) $acc) 1252

  $d = Join-Path $cue '8 Pauses between tracks'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.flac') 5 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 8 - pauses between tracks' @('Album.flac') @(5) $five -Pauses)

  $d = Join-Path $cue '9 MP3 with cue'; New-Item -ItemType Directory -Force $d | Out-Null
  New-AlbumFile (Join-Path $d 'Album.mp3') 5 @('-c:a', 'libmp3lame', '-b:a', '192k')
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 9 - MP3 with cue' @('Album.mp3') @(5) $five)

  # the cue sheet as the CUESHEET tag of the FLAC file, no cue file beside it.
  # The tags go through a metadata file: a line break in a value is written
  # as a backslash and a line break there.
  $d = Join-Path $cue '10 Cue sheet inside the FLAC file'; New-Item -ItemType Directory -Force $d | Out-Null
  $file = Join-Path $d 'Album.flac'
  $sheet = (New-CueText 'Cue test 10 - cue sheet inside the file' @('Album.wav') @(5) $five).Replace("`r`n", "`n").TrimEnd("`n")
  $metaFile = Join-Path $d 'tags.ffmeta'
  $meta = ";FFMETADATA1`ntitle=WHOLE FILE - must not show as a track`nalbum=WHOLE FILE`nartist=Aulumic format test`nCUESHEET=" + $sheet.Replace("`n", "\`n") + "`n"
  [IO.File]::WriteAllText($metaFile, $meta, (New-Object Text.UTF8Encoding $false))
  $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-AlbumSource 5), '-f', 'ffmetadata', '-i', $metaFile,
         '-map', '0:a', '-map_metadata', '1') + $flac + @($file)
  & $Ffmpeg @a
  if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $file") } else { $made++ }
  Remove-Item -LiteralPath $metaFile -Force -Confirm:$false

  # sheets of older rips, in the code page of the PC they were made on. The
  # texts are built from their code points: this script is plain ASCII.
  function Get-Text([int[]]$Codes) { -join ($Codes | ForEach-Object { [char]$_ }) }

  # Russian, Windows-1251; the sheet names the file in Russian and as .wav
  $d = Join-Path $cue '11 Russian cue, Windows-1251'; New-Item -ItemType Directory -Force $d | Out-Null
  $ruAlbum = Get-Text @(0x410, 0x43B, 0x44C, 0x431, 0x43E, 0x43C)
  $ruBeep = Get-Text @(0x441, 0x438, 0x433, 0x43D, 0x430, 0x43B)
  $ru = @(((Get-Text @(0x41E, 0x434, 0x438, 0x43D)) + " $ruBeep (one beep)"),
          ((Get-Text @(0x414, 0x432, 0x430)) + " $ruBeep" + [char]0x430 + " (two beeps)"),
          ((Get-Text @(0x422, 0x440, 0x438)) + " $ruBeep" + [char]0x430 + " (three beeps)"))
  New-AlbumFile (Join-Path $d 'Album.flac') 3 $flac
  if (Test-Path -LiteralPath (Join-Path $d 'Album.flac')) {
    if (Test-Path -LiteralPath (Join-Path $d "$ruAlbum.flac")) { Remove-Item -LiteralPath (Join-Path $d "$ruAlbum.flac") -Force -Confirm:$false }
    Rename-Item -LiteralPath (Join-Path $d 'Album.flac') -NewName "$ruAlbum.flac"
  }
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 11 - Russian, Windows-1251' @("$ruAlbum.wav") @(3) $ru) 1251

  # Japanese, Shift-JIS
  $d = Join-Path $cue '12 Japanese cue, Shift-JIS'; New-Item -ItemType Directory -Force $d | Out-Null
  $jaBeep = Get-Text @(0x30D3, 0x30FC, 0x30D7)
  $ja = @(("$jaBeep" + (Get-Text @(0x4E00, 0x56DE)) + " (one beep)"),
          ("$jaBeep" + (Get-Text @(0x4E8C, 0x56DE)) + " (two beeps)"),
          ("$jaBeep" + (Get-Text @(0x4E09, 0x56DE)) + " (three beeps)"))
  New-AlbumFile (Join-Path $d 'Album.flac') 3 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 12 - Japanese, Shift-JIS' @('Album.flac') @(3) $ja) 932

  # Chinese, GBK
  $d = Join-Path $cue '13 Chinese cue, GBK'; New-Item -ItemType Directory -Force $d | Out-Null
  $zh = @(((Get-Text @(0x7B2C, 0x4E00, 0x9996)) + " (one beep)"),
          ((Get-Text @(0x7B2C, 0x4E8C, 0x9996)) + " (two beeps)"),
          ((Get-Text @(0x7B2C, 0x4E09, 0x9996)) + " (three beeps)"))
  New-AlbumFile (Join-Path $d 'Album.flac') 3 $flac
  Set-CueFile (Join-Path $d 'Album.cue') (New-CueText 'Cue test 13 - Chinese, GBK' @('Album.flac') @(3) $zh) 936
}

# ---- WAV beyond the ordinary header -----------------------------------------------
# RF64 is the form of a WAV file of more than 4 GB; ffmpeg writes it for a small
# file too when told to, so no file of that size is needed.

if (($Only -eq '') -or ($Only -eq 'WAV RF64')) {
  $d = Join-Path $Out 'WAV RF64'; New-Item -ItemType Directory -Force $d | Out-Null
  $lay = $Layouts | Where-Object { $_.Freq.Count -eq 2 } | Select-Object -First 1
  $track = 0
  foreach ($rate in 44100, 352800) {
    $track++
    $what = "WAV RF64 24/$(Get-RateText $rate) $($lay.Name)"
    $file = Join-Path $d ("{0:00} WAV RF64 24-{1} {2}.wav" -f $track, (Get-RateText $rate), $lay.Name)
    $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-CheckSource $lay $rate), '-c:a', 'pcm_s24le', '-rf64', 'always',
           '-metadata', "title=$what", '-metadata', 'album=Format test - WAV RF64', '-metadata', 'artist=Aulumic format test', '-metadata', "track=$track", $file)
    & $Ffmpeg @a
    if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $what") } else { $made++ }
  }
}

# ---- layouts beside the usual ones --------------------------------------------------
# WAV (the channel mask of its header) and AIFF (its CHAN chunk), 16 bit at
# 44.1 kHz. Which side each channel must be heard on is in the README.

if (($Only -eq '') -or ($Only -eq 'Layouts')) {
  foreach ($fmt in ($Formats | Where-Object { $_.Name -in 'WAV', 'AIFF' })) {
    $dir = Join-Path $Out (Join-Path 'Layouts' $fmt.Name)
    New-Item -ItemType Directory -Force $dir | Out-Null
    $track = 0
    foreach ($odd in $OddLayouts) {
      $track++
      $lay = @{ Name = $odd.Name; Ff = $odd.Ff; Freq = @($odd.Ch | ForEach-Object { $ChannelFreq[$_] }) }
      $what = "$($fmt.Name) $($odd.Name): $($odd.Ch -join ' ')"
      $file = Join-Path $dir ("{0:00} {1} 16-44.1 {2}.{3}" -f $track, $fmt.Name, $odd.Name, $fmt.Ext)
      $a = @('-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', (Get-CheckSource $lay 44100)) +
           $fmt.Args[16] +
           @('-metadata', "title=$what", '-metadata', "album=Format test - layouts in $($fmt.Name)",
             '-metadata', 'artist=Aulumic format test', '-metadata', "track=$track", $file)
      & $Ffmpeg @a
      if (($LASTEXITCODE -ne 0) -or -not (Test-Path -LiteralPath $file)) { $failed.Add("not made: $what") } else { $made++ }
    }
  }
}

# ---- DSD -----------------------------------------------------------------------

if ($Only -eq '') {
  & $Sim dsdtest $Out | Out-Null
  $dsd = @(Get-ChildItem -LiteralPath $Out -Recurse -File | Where-Object { $_.Extension -in '.dsf', '.dff' })
  $made += $dsd.Count
  if ($dsd.Count -ne 16) { $failed.Add("DSD: $($dsd.Count) files instead of 16") }
}

# ---- a note in the folder ------------------------------------------------------

$note = @'
Aulumic format test files
=========================

Every file holds a channel check:

  second 0: one beep in channel 1 (front left)
  second 1: two beeps in channel 2 (front right)
  second 2: three beeps in channel 3, and so on - one second per channel
  then two seconds of all channels together

Channel order: front left, front right, centre, LFE (a low 80 Hz), then the
surround channels. Every channel has its own pitch.

A DSD file with more than two channels is always converted to PCM for this.

Files with more than two channels are mixed to stereo: the fronts on their
side, the centre in the middle, the surrounds on their side but lower, and
nothing from the LFE channel.

File names: number, format, bit depth - sample rate in kHz, layout. An MP3
file has its bit rate (or VBR for a variable one) in place of the bit depth.

The folder Cue: cue files
-------------------------
A cue file says where the tracks begin in a music file that holds a whole
album. Every track of these albums is four seconds long and has as many
beeps as its number. What the library must show, per folder (each is an
album "Cue test n - ..."; nothing may appear twice, and no track may be
called WHOLE FILE, WRONG or FROM THE CUE):

  1 Image and cue                 5 tracks: One beep .. Five beeps
  2 Cue names wav, file is flac   5 tracks (the cue names Album.wav)
  3 Cue with one file per track   3 tracks, named "Track n (from the
                                  file's own tags)": the cue is ignored
  4 Two cues for one file         5 tracks, from Album.cue
  5 Cue without its file          1 track: A single track
  6 Double album in one cue       3 tracks on disc 1, 2 on disc 2
  7 Cue not in UTF-8              3 tracks with accented letters:
                                  Cafe, Garcon, Strasse with their accents
  8 Pauses between tracks         5 tracks; the pause before a track is
                                  the end of the track before it
  9 MP3 with cue                  5 tracks
  10 Cue sheet inside the FLAC file
                                  5 tracks; there is no cue file, the
                                  sheet is the CUESHEET tag of Album.flac
  11 Russian cue, Windows-1251    3 tracks with Russian titles (Cyrillic
                                  letters, then the beeps in English); the
                                  music file has a Russian name and the
                                  cue names it as .wav
  12 Japanese cue, Shift-JIS      3 tracks with Japanese titles
  13 Chinese cue, GBK             3 tracks with Chinese titles

The sheets of 11 to 13 are in the code page of the country, not in Unicode:
wrong letters in their titles, or 11 as one track called WHOLE FILE, mean
the code page was not found. Code page of cue files in Preferences >
Library > Cue files must be on Automatic.

With "Read cue files" switched off (Preferences > Library) every Album file
is one track called WHOLE FILE.

The folder WAV RF64
-------------------
RF64 is how a WAV file of more than 4 GB is written. These two are small,
but in that form: they must appear with their titles and play like any WAV
file (the usual channel check). Their tags cannot be edited.

The folder Layouts
------------------
WAV and AIFF files in channel layouts beside the usual ones. The file says
what each channel is, and the title of a track lists its channels in the
order of the beeps:

  FL  front left          on the left
  FR  front right         on the right
  FC  centre              in the middle
  LFE                     not heard (silence for that second)
  BL, SL, FLC             back, side and front-of-centre left: on the left, lower
  BR, SR, FRC             the same on the right
  BC  back centre         in the middle, lower

A second that is heard on the wrong side, or an LFE second that is heard,
means the layout of the file was not read.
Made by Tools\MakeFormatTest.ps1; the folder can be deleted and made again.
'@
[IO.File]::WriteAllText((Join-Path $Out 'README.txt'), $note, (New-Object Text.UTF8Encoding $false))

# ---- check with the engine -----------------------------------------------------

$Part = $Out
if ($Only -ne '') { $Part = Join-Path $Out $Only }
if ($Check) {
  $checked = 0
  foreach ($f in (Get-ChildItem -LiteralPath $Part -Recurse -File | Where-Object { ($_.Name -ne 'README.txt') -and ($_.Extension -ne '.cue') })) {
    $checked++
    $res = & $Sim bench $f.FullName --secs=0 --resample=0 2>&1 | ForEach-Object { "$_" }
    if (-not ($res | Select-String -Pattern '^RESULT mode=bench' -Quiet)) {
      $failed.Add("does not decode: $($f.FullName.Substring($Out.Length + 1))")
    }
  }
}

$size = (Get-ChildItem -LiteralPath $Part -Recurse -File | Measure-Object Length -Sum).Sum
"{0} files, {1:N2} GB in {2}" -f $made, ($size / 1GB), $Part
if ($Check) { "$checked files decoded by the engine" }
foreach ($f in $failed) { "FAILED  $f" }

if (($CopyTo -ne '') -and ($failed.Count -eq 0)) {
  if ($Only -ne '') {
    robocopy $Part (Join-Path $CopyTo $Only) /E /NFL /NDL /NJH /NP | Select-Object -Last 8
    Copy-Item -LiteralPath (Join-Path $Out 'README.txt') -Destination (Join-Path $CopyTo 'README.txt') -Force
  } else {
    robocopy $Out $CopyTo /E /NFL /NDL /NJH /NP | Select-Object -Last 8
  }
  if ($LASTEXITCODE -ge 8) { $failed.Add('copy failed') }
}
exit $failed.Count
