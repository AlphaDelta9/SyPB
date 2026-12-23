<#
.SYNOPSIS
    Convert Counter-Strike: Condition Zero / CS 1.6 / CSN:S default GoldSrc .nav (v5)
    navigation mesh files into SyPB .pwf (PODWAY! v7) waypoint files.

.EXAMPLE
    .\Convert-NavToPwf.ps1 -InputFile "C:\maps\de_dust2.nav" -OutputFile "C:\wptdefault\de_dust2.pwf"

.EXAMPLE
    .\Convert-NavToPwf.ps1 -BatchDir "C:\maps" -OutDir "C:\wptdefault"
#>

[CmdletBinding(DefaultParameterSetName = 'Single')]
param(
    [Parameter(ParameterSetName = 'Single', Mandatory = $true, Position = 0)]
    [string]$InputFile,

    [Parameter(ParameterSetName = 'Single', Mandatory = $true, Position = 1)]
    [string]$OutputFile,

    [Parameter(ParameterSetName = 'Batch', Mandatory = $true)]
    [string]$BatchDir,

    [Parameter(ParameterSetName = 'Batch')]
    [string]$OutDir,

    [string]$Author = 'nav_to_pwf'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# SyPB constants from SyPB_BOT/include/core.h and version.h
$FV_WAYPOINT = 7
$CONST_MAX_PATH_INDEX = 8
$CONST_MAX_WAYPOINTS = 1024

$WAYPOINT_CROUCH = 1 -shl 2
$WAYPOINT_GOAL = 1 -shl 4
$WAYPOINT_RESCUE = 1 -shl 6
$PATHFLAG_JUMP = 1 -shl 0

# GoldSrc CS:CZ .nav v5 constants (0xFEEDFACE avoids PS 5.1 signed Int32 literal overflow)
[uint32]$NAV_MAGIC = [BitConverter]::ToUInt32([byte[]](0xCE, 0xFA, 0xED, 0xFE), 0)
$NAV_CROUCH = 1 -shl 0
$NAV_JUMP = 1 -shl 1

function Convert-NavBytesToPwfBytes {
    param(
        [byte[]]$Data,
        [string]$MapName,
        [string]$AuthorName
    )

    $ms = New-Object System.IO.MemoryStream(,$Data)
    $br = New-Object System.IO.BinaryReader($ms)
    try {
        $magic = $br.ReadUInt32()
        if ($magic -ne $NAV_MAGIC) {
            throw ("Invalid .nav magic: 0x{0:X8} (expected 0x{1:X8})" -f $magic, $NAV_MAGIC)
        }

        $version = $br.ReadUInt32()
        if ($version -ne 5) {
            throw "Unsupported .nav version: $version (expected GoldSrc v5)"
        }

        [void]$br.ReadUInt32() # bspSize
        $placeCount = $br.ReadUInt16()
        $places = New-Object System.Collections.Generic.List[string]
        for ($p = 0; $p -lt $placeCount; $p++) {
            $nameLen = $br.ReadUInt16()
            $rawName = $br.ReadBytes($nameLen)
            $zeroIdx = [Array]::IndexOf($rawName, [byte]0)
            if ($zeroIdx -ge 0) {
                $placeName = [System.Text.Encoding]::UTF8.GetString($rawName, 0, $zeroIdx)
            } else {
                $placeName = [System.Text.Encoding]::UTF8.GetString($rawName)
            }
            $places.Add($placeName)
        }

        $areaCount = $br.ReadUInt32()
        if ($areaCount -eq 0) {
            throw 'No navigation areas found in .nav file'
        }

        $areas = New-Object System.Collections.Generic.List[object]
        for ($a = 0; $a -lt $areaCount; $a++) {
            $areaId = $br.ReadUInt32()
            $flags = $br.ReadByte()

            $nwX = $br.ReadSingle()
            $nwY = $br.ReadSingle()
            $nwZ = $br.ReadSingle()
            $seX = $br.ReadSingle()
            $seY = $br.ReadSingle()
            $seZ = $br.ReadSingle()
            $neZ = $br.ReadSingle()
            $swZ = $br.ReadSingle()

            $connections = New-Object System.Collections.Generic.List[uint32]
            for ($dir = 0; $dir -lt 4; $dir++) {
                $connCount = $br.ReadUInt32()
                for ($c = 0; $c -lt $connCount; $c++) {
                    $connections.Add($br.ReadUInt32())
                }
            }

            $hidingCount = $br.ReadByte()
            for ($h = 0; $h -lt $hidingCount; $h++) {
                [void]$br.ReadUInt32() # spotId
                [void]$br.ReadSingle(); [void]$br.ReadSingle(); [void]$br.ReadSingle() # pos
                [void]$br.ReadByte()   # flags
            }

            $approachCount = $br.ReadByte()
            for ($ap = 0; $ap -lt $approachCount; $ap++) {
                [void]$br.ReadUInt32() # here
                [void]$br.ReadUInt32() # prev
                [void]$br.ReadByte()   # method
                [void]$br.ReadUInt32() # next
                [void]$br.ReadByte()   # how
            }

            $encounterCount = $br.ReadUInt32()
            for ($e = 0; $e -lt $encounterCount; $e++) {
                [void]$br.ReadUInt32() # from
                [void]$br.ReadByte()   # fromDir
                [void]$br.ReadUInt32() # to
                [void]$br.ReadByte()   # toDir
                $spotCount = $br.ReadByte()
                for ($s = 0; $s -lt $spotCount; $s++) {
                    [void]$br.ReadUInt32() # spotId
                    [void]$br.ReadByte()   # t
                }
            }

            $placeId = $br.ReadUInt16()

            [float]$cx = ($nwX + $seX) * 0.5
            [float]$cy = ($nwY + $seY) * 0.5
            [float]$cz = ($nwZ + $seZ + $neZ + $swZ) * 0.25 + 36.0
            [float]$width = [Math]::Abs($seX - $nwX)
            [float]$height = [Math]::Abs($seY - $nwY)
            [float]$radius = [Math]::Max(16.0, [Math]::Min(96.0, [Math]::Min($width, $height) * 0.45))

            $areas.Add([PSCustomObject]@{
                Order       = $a
                Id          = $areaId
                Flags       = $flags
                X           = $cx
                Y           = $cy
                Z           = $cz
                Radius      = $radius
                AreaSize    = $width * $height
                Connections = $connections
                PlaceId     = $placeId
            })
        }
    }
    finally {
        $br.Dispose()
        $ms.Dispose()
    }

    $origCount = $areas.Count
    if ($areas.Count -gt $CONST_MAX_WAYPOINTS) {
        $keptIds = New-Object System.Collections.Generic.HashSet[uint32]
        $areas | Sort-Object -Property AreaSize -Descending | Select-Object -First $CONST_MAX_WAYPOINTS | ForEach-Object {
            [void]$keptIds.Add($_.Id)
        }
        $areas = @($areas | Where-Object { $keptIds.Contains($_.Id) } | Sort-Object -Property Order)
    }

    $idToIdx = @{}
    for ($i = 0; $i -lt $areas.Count; $i++) {
        $idToIdx[$areas[$i].Id] = $i
    }

    $outMs = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($outMs)
    try {
        # WaypointHeader (80 bytes)
        $hdrMagic = New-Object byte[] 8
        [System.Text.Encoding]::ASCII.GetBytes('PODWAY!').CopyTo($hdrMagic, 0)
        $bw.Write($hdrMagic)
        $bw.Write([int32]$FV_WAYPOINT)
        $bw.Write([int32]$areas.Count)

        $mapBuf = New-Object byte[] 32
        $mapAscii = [System.Text.Encoding]::ASCII.GetBytes($MapName)
        [Array]::Copy($mapAscii, 0, $mapBuf, 0, [Math]::Min(31, $mapAscii.Length))
        $bw.Write($mapBuf)

        $authorBuf = New-Object byte[] 32
        $authorAscii = [System.Text.Encoding]::ASCII.GetBytes($AuthorName)
        [Array]::Copy($authorAscii, 0, $authorBuf, 0, [Math]::Min(31, $authorAscii.Length))
        $bw.Write($authorBuf)

        # Path entries (204 bytes each)
        for ($idx = 0; $idx -lt $areas.Count; $idx++) {
            $area = $areas[$idx]
            [int32]$wpFlags = 0
            if ($area.Flags -band $NAV_CROUCH) {
                $wpFlags = $wpFlags -bor $WAYPOINT_CROUCH
            }

            $placeIdx = [int]$area.PlaceId - 1
            if ($placeIdx -ge 0 -and $placeIdx -lt $places.Count) {
                $lowPlace = $places[$placeIdx].ToLowerInvariant()
                if ($lowPlace.Contains('bombsite') -or $lowPlace.Contains('escape')) {
                    $wpFlags = $wpFlags -bor $WAYPOINT_GOAL
                } elseif ($lowPlace.Contains('rescue')) {
                    $wpFlags = $wpFlags -bor $WAYPOINT_RESCUE
                }
            }

            $seen = New-Object System.Collections.Generic.HashSet[int]
            [void]$seen.Add($idx)
            $neighbors = New-Object System.Collections.Generic.List[object]

            foreach ($cid in $area.Connections) {
                if (-not $idToIdx.ContainsKey($cid)) { continue }
                $nIdx = [int]$idToIdx[$cid]
                if (-not $seen.Add($nIdx)) { continue }

                $nArea = $areas[$nIdx]
                $dx = [double]$area.X - [double]$nArea.X
                $dy = [double]$area.Y - [double]$nArea.Y
                $dz = [double]$area.Z - [double]$nArea.Z
                [int32]$dist = [int32][Math]::Round([Math]::Sqrt($dx * $dx + $dy * $dy + $dz * $dz))

                $neighbors.Add([PSCustomObject]@{ Dist = $dist; Idx = $nIdx })
            }

            $selected = @($neighbors | Sort-Object -Property Dist | Select-Object -First $CONST_MAX_PATH_INDEX)

            $bw.Write([int32]$idx)
            $bw.Write([int32]$wpFlags)
            $bw.Write([float]$area.X)
            $bw.Write([float]$area.Y)
            $bw.Write([float]$area.Z)
            $bw.Write([float]$area.Radius)
            # campStartX, campStartY, campEndX, campEndY
            $bw.Write([float]0.0); $bw.Write([float]0.0); $bw.Write([float]0.0); $bw.Write([float]0.0)

            # index[8] (int16)
            for ($s = 0; $s -lt $CONST_MAX_PATH_INDEX; $s++) {
                if ($s -lt $selected.Count) { $bw.Write([int16]$selected[$s].Idx) } else { $bw.Write([int16]-1) }
            }
            # connectionFlags[8] (uint16)
            for ($s = 0; $s -lt $CONST_MAX_PATH_INDEX; $s++) {
                [uint16]$cFlag = 0
                if ($s -lt $selected.Count) {
                    if ($areas[$selected[$s].Idx].Flags -band $NAV_JUMP) {
                        $cFlag = [uint16]$PATHFLAG_JUMP
                    }
                }
                $bw.Write($cFlag)
            }
            # connectionVelocity[8] (8 * 3 floats)
            for ($s = 0; $s -lt ($CONST_MAX_PATH_INDEX * 3); $s++) {
                $bw.Write([float]0.0)
            }
            # distances[8] (int32)
            for ($s = 0; $s -lt $CONST_MAX_PATH_INDEX; $s++) {
                if ($s -lt $selected.Count) { $bw.Write([int32]$selected[$s].Dist) } else { $bw.Write([int32]0) }
            }
            # vis.stand, vis.crouch (uint16, uint16)
            $bw.Write([uint16]0)
            $bw.Write([uint16]0)
        }

        $bw.Flush()
        return [PSCustomObject]@{
            Bytes     = $outMs.ToArray()
            OrigCount = $origCount
            KeptCount = $areas.Count
        }
    }
    finally {
        $bw.Dispose()
        $outMs.Dispose()
    }
}

function Convert-NavFile {
    param(
        [string]$Src,
        [string]$Dst
    )
    $raw = [System.IO.File]::ReadAllBytes($Src)
    $mapName = [System.IO.Path]::GetFileNameWithoutExtension($Src)
    $res = Convert-NavBytesToPwfBytes -Data $raw -MapName $mapName -AuthorName $Author

    $parent = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($Dst))
    if (-not [string]::IsNullOrEmpty($parent) -and -not (Test-Path -LiteralPath $parent)) {
        [void](New-Item -ItemType Directory -Path $parent -Force)
    }

    [System.IO.File]::WriteAllBytes($Dst, $res.Bytes)
    return $res
}

if ($PSCmdlet.ParameterSetName -eq 'Batch') {
    if (-not $OutDir) { $OutDir = $BatchDir }
    $converted = 0
    $failed = 0
    Get-ChildItem -LiteralPath $BatchDir -Filter '*.nav' -File | Sort-Object Name | ForEach-Object {
        $dst = Join-Path $OutDir ($_.BaseName + '.pwf')
        try {
            $res = Convert-NavFile -Src $_.FullName -Dst $dst
            Write-Host ("[OK] {0} -> {1} ({2}/{3} waypoints)" -f $_.Name, ([System.IO.Path]::GetFileName($dst)), $res.KeptCount, $res.OrigCount)
            $converted++
        } catch {
            Write-Warning ("[ERR] {0}: {1}" -f $_.Name, $_.Exception.Message)
            $failed++
        }
    }
    Write-Host "Done: $converted converted, $failed failed."
    if ($failed -gt 0) { exit 1 }
    exit 0
}

$res = Convert-NavFile -Src $InputFile -Dst $OutputFile
Write-Host ("[OK] {0} -> {1} ({2}/{3} waypoints)" -f $InputFile, $OutputFile, $res.KeptCount, $res.OrigCount)
