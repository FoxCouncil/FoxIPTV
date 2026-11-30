# Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent))

Add-Type -AssemblyName System.Drawing

$Catalog = Join-Path $Root 'apple\App\Assets.xcassets'
$Brand = Join-Path $Catalog 'App Icon & Top Shelf Image.brandassets'
$Info = [ordered]@{ author = 'xcode'; version = 1 }
$ArtShare = 0.8
$LargestIcnsPicture = 'ic10'

function Read-IconArt([string]$Path)
{
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $offset = 8

    while ($offset -lt $bytes.Length)
    {
        $kind = [System.Text.Encoding]::ASCII.GetString($bytes, $offset, 4)
        $length = ([int]$bytes[$offset + 4] -shl 24) -bor ([int]$bytes[$offset + 5] -shl 16) -bor ([int]$bytes[$offset + 6] -shl 8) -bor [int]$bytes[$offset + 7]

        if ($kind -eq $LargestIcnsPicture)
        {
            $stream = [System.IO.MemoryStream]::new($bytes, $offset + 8, $length - 8)

            return [System.Drawing.Bitmap]::new($stream)
        }

        $offset += $length
    }

    throw "No $LargestIcnsPicture picture in $Path"
}

function Save-IconJson($Value, [string]$Path)
{
    New-Item -ItemType Directory -Force (Split-Path $Path -Parent) | Out-Null

    $Value | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Path -Encoding utf8NoBOM

    Write-Output "wrote $Path"
}

function Save-IconPicture($Art, [int]$Width, [int]$Height, [bool]$Field, [bool]$Glyph, [string]$Path)
{
    New-Item -ItemType Directory -Force (Split-Path $Path -Parent) | Out-Null

    $format = if ($Field) { [System.Drawing.Imaging.PixelFormat]::Format24bppRgb } else { [System.Drawing.Imaging.PixelFormat]::Format32bppArgb }
    $bitmap = [System.Drawing.Bitmap]::new($Width, $Height, $format)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)

    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.Clear($(if ($Field) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::Transparent }))

    if ($Glyph)
    {
        $side = [Math]::Min($Width, $Height) * $ArtShare

        $graphics.DrawImage($Art, [float](($Width - $side) / 2), [float](($Height - $side) / 2), [float]$side, [float]$side)
    }

    $graphics.Dispose()
    $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()

    Write-Output "wrote $Path"
}

$art = Read-IconArt (Join-Path $Root 'src\FoxIPTV\Assets\FoxIPTV.icns')

Save-IconJson ([ordered]@{ info = $Info }) (Join-Path $Catalog 'Contents.json')

Save-IconPicture $art 1024 1024 $true $true (Join-Path $Catalog 'AppIcon.appiconset\AppIcon.png')
Save-IconJson ([ordered]@{ images = @([ordered]@{ filename = 'AppIcon.png'; idiom = 'universal'; platform = 'ios'; size = '1024x1024' }); info = $Info }) (Join-Path $Catalog 'AppIcon.appiconset\Contents.json')

$layers = @('Front', 'Back')

$stacks = @(
    @{ Name = 'App Icon'; Sizes = @(@{ Width = 400; Height = 240; Suffix = ''; Scale = '1x' }, @{ Width = 800; Height = 480; Suffix = '@2x'; Scale = '2x' }) },
    @{ Name = 'App Icon - App Store'; Sizes = @(@{ Width = 1280; Height = 768; Suffix = ''; Scale = $null }) }
)

foreach ($stack in $stacks)
{
    $stackPath = Join-Path $Brand "$($stack.Name).imagestack"

    Save-IconJson ([ordered]@{ info = $Info; layers = @($layers | ForEach-Object { [ordered]@{ filename = "$_.imagestacklayer" } }) }) (Join-Path $stackPath 'Contents.json')

    foreach ($layer in $layers)
    {
        $layerPath = Join-Path $stackPath "$layer.imagestacklayer"
        $images = [System.Collections.Generic.List[object]]::new()

        Save-IconJson ([ordered]@{ info = $Info }) (Join-Path $layerPath 'Contents.json')

        foreach ($size in $stack.Sizes)
        {
            $file = "$($layer.ToLower())$($size.Suffix).png"
            $image = [ordered]@{ filename = $file; idiom = 'tv' }

            if ($size.Scale)
            {
                $image.scale = $size.Scale
            }

            Save-IconPicture $art $size.Width $size.Height ($layer -eq 'Back') ($layer -eq 'Front') (Join-Path $layerPath "Content.imageset\$file")

            $images.Add($image)
        }

        Save-IconJson ([ordered]@{ images = $images; info = $Info }) (Join-Path $layerPath 'Content.imageset\Contents.json')
    }
}

$shelves = @(
    @{ Name = 'Top Shelf Image'; File = 'top-shelf'; Width = 1920 },
    @{ Name = 'Top Shelf Image Wide'; File = 'top-shelf-wide'; Width = 2320 }
)

foreach ($shelf in $shelves)
{
    $setPath = Join-Path $Brand "$($shelf.Name).imageset"
    $images = [System.Collections.Generic.List[object]]::new()

    foreach ($factor in @(1, 2))
    {
        $file = if ($factor -eq 1) { "$($shelf.File).png" } else { "$($shelf.File)@2x.png" }

        Save-IconPicture $art ($shelf.Width * $factor) (720 * $factor) $true $true (Join-Path $setPath $file)

        $images.Add([ordered]@{ filename = $file; idiom = 'tv'; scale = "${factor}x" })
    }

    Save-IconJson ([ordered]@{ images = $images; info = $Info }) (Join-Path $setPath 'Contents.json')
}

$assets = @(
    [ordered]@{ filename = 'App Icon - App Store.imagestack'; idiom = 'tv'; role = 'primary-app-icon'; size = '1280x768' },
    [ordered]@{ filename = 'App Icon.imagestack'; idiom = 'tv'; role = 'primary-app-icon'; size = '400x240' },
    [ordered]@{ filename = 'Top Shelf Image Wide.imageset'; idiom = 'tv'; role = 'top-shelf-image-wide'; size = '2320x720' },
    [ordered]@{ filename = 'Top Shelf Image.imageset'; idiom = 'tv'; role = 'top-shelf-image'; size = '1920x720' }
)

Save-IconJson ([ordered]@{ assets = $assets; info = $Info }) (Join-Path $Brand 'Contents.json')

$art.Dispose()
