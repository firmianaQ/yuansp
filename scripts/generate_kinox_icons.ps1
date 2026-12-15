$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$srcPath = Join-Path $root "design\logo\kinox_logo_source.jpg"

Add-Type -AssemblyName System.Drawing
$refs = [AppDomain]::CurrentDomain.GetAssemblies() |
    Where-Object { -not $_.IsDynamic -and $_.Location -and ($_.GetName().Name -match 'Drawing|GdiPlus|Windows\.Core') } |
    ForEach-Object { $_.Location } |
    Select-Object -Unique

Add-Type -ReferencedAssemblies $refs -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;

public class KinoxIconGen {
    public static Bitmap LoadAndTightCrop(string srcPath, out Bitmap transparentSymbol, out Bitmap monoSymbol) {
        using (var raw = new Bitmap(srcPath)) {
            int w = raw.Width, h = raw.Height;
            int minX = w, minY = h, maxX = 0, maxY = 0;
            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    Color c = raw.GetPixel(x, y);
                    if (c.R > 42 && (c.R - c.G) > 20) {
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
            }
            int sw = maxX - minX + 1;
            int sh = maxY - minY + 1;
            int side = Math.Max(sw, sh);

            transparentSymbol = new Bitmap(1024, 1024, PixelFormat.Format32bppArgb);
            monoSymbol = new Bitmap(1024, 1024, PixelFormat.Format32bppArgb);
            int pad = (int)(1024 * 0.16);
            int targetSide = 1024 - pad * 2;
            double scale = (double)targetSide / side;
            int drawW = (int)Math.Round(sw * scale);
            int drawH = (int)Math.Round(sh * scale);
            int offX = (1024 - drawW) / 2;
            int offY = (1024 - drawH) / 2;

            var tightAlpha = new Bitmap(sw, sh, PixelFormat.Format32bppArgb);
            var tightMono = new Bitmap(sw, sh, PixelFormat.Format32bppArgb);
            for (int y = 0; y < sh; y++) {
                for (int x = 0; x < sw; x++) {
                    Color c = raw.GetPixel(minX + x, minY + y);
                    int redness = c.R - Math.Max(c.G, c.B);
                    int alpha = 0;
                    if (redness >= 45) alpha = 255;
                    else if (redness > 10) alpha = (int)((redness - 10) * 255.0 / 35.0);
                    if (alpha > 0) {
                        tightAlpha.SetPixel(x, y, Color.FromArgb(alpha, c.R, c.G, c.B));
                        tightMono.SetPixel(x, y, Color.FromArgb(alpha, 255, 255, 255));
                    }
                }
            }

            using (var g = Graphics.FromImage(transparentSymbol)) {
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(tightAlpha, offX, offY, drawW, drawH);
            }
            using (var g = Graphics.FromImage(monoSymbol)) {
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(tightMono, offX, offY, drawW, drawH);
            }
            tightAlpha.Dispose();
            tightMono.Dispose();

            var master = new Bitmap(1024, 1024, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(master)) {
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                using (var bg = new LinearGradientBrush(
                    new Rectangle(0, 0, 1024, 1024),
                    Color.FromArgb(255, 22, 22, 22),
                    Color.FromArgb(255, 10, 10, 10),
                    135f)) {
                    g.FillRectangle(bg, 0, 0, 1024, 1024);
                }
                g.DrawImage(transparentSymbol, 0, 0, 1024, 1024);
            }
            return master;
        }
    }

    public static GraphicsPath RoundedRect(RectangleF bounds, float radius) {
        float d = radius * 2;
        var path = new GraphicsPath();
        path.AddArc(bounds.X, bounds.Y, d, d, 180, 90);
        path.AddArc(bounds.Right - d, bounds.Y, d, d, 270, 90);
        path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
        path.AddArc(bounds.X, bounds.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    public static Bitmap RenderVariant(Bitmap master, int size, double cornerRatio, bool circle, double contentScale) {
        var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.HighQuality;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.Clear(Color.Transparent);

            float pad = (float)((1.0 - contentScale) * size / 2.0);
            var rect = new RectangleF(pad, pad, size - pad * 2, size - pad * 2);

            if (circle) {
                using (var p = new GraphicsPath()) {
                    p.AddEllipse(rect);
                    g.SetClip(p);
                    g.DrawImage(master, rect);
                }
            } else if (cornerRatio > 0) {
                using (var p = RoundedRect(rect, (float)(rect.Width * cornerRatio))) {
                    g.SetClip(p);
                    g.DrawImage(master, rect);
                }
            } else {
                g.DrawImage(master, rect);
            }
        }
        return bmp;
    }

    public static Bitmap RenderScaledCentered(Bitmap src, int size, double scale) {
        var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.HighQuality;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.Clear(Color.Transparent);
            float drawSize = (float)(size * scale);
            float off = (size - drawSize) / 2f;
            g.DrawImage(src, off, off, drawSize, drawSize);
        }
        return bmp;
    }

    public static void SaveMultiResIco(Bitmap master, int[] sizes, string icoPath, double cornerRatio) {
        var pngBlobs = new byte[sizes.Length][];
        for (int i = 0; i < sizes.Length; i++) {
            using (var b = RenderVariant(master, sizes[i], cornerRatio, false, 1.0))
            using (var ms = new MemoryStream()) {
                b.Save(ms, ImageFormat.Png);
                pngBlobs[i] = ms.ToArray();
            }
        }
        using (var fs = new FileStream(icoPath, FileMode.Create, FileAccess.Write))
        using (var bw = new BinaryWriter(fs)) {
            bw.Write((ushort)0);
            bw.Write((ushort)1);
            bw.Write((ushort)sizes.Length);
            int offset = 6 + 16 * sizes.Length;
            for (int i = 0; i < sizes.Length; i++) {
                int sz = sizes[i];
                bw.Write((byte)(sz >= 256 ? 0 : sz));
                bw.Write((byte)(sz >= 256 ? 0 : sz));
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((ushort)1);
                bw.Write((ushort)32);
                bw.Write((uint)pngBlobs[i].Length);
                bw.Write((uint)offset);
                offset += pngBlobs[i].Length;
            }
            for (int i = 0; i < sizes.Length; i++) {
                bw.Write(pngBlobs[i]);
            }
        }
    }
}
"@

$transSym = $null
$monoSym = $null
$master = [KinoxIconGen]::LoadAndTightCrop($srcPath, [ref]$transSym, [ref]$monoSym)
$master.Save((Join-Path $root "design\logo\kinox_logo_1024.png"), [System.Drawing.Imaging.ImageFormat]::Png)
$transSym.Save((Join-Path $root "design\logo\kinox_symbol_1024.png"), [System.Drawing.Imaging.ImageFormat]::Png)

# 1. Windows ICO
[KinoxIconGen]::SaveMultiResIco($master, @(16, 24, 32, 48, 64, 128, 256), (Join-Path $root "app\windows\runner\resources\app_icon.ico"), 0.18)

# 2. macOS AppIcon
Get-ChildItem (Join-Path $root "app\macos\Runner\Assets.xcassets\AppIcon.appiconset\app_icon_*.png") | ForEach-Object {
    $img = [System.Drawing.Image]::FromFile($_.FullName); $sz = $img.Width; $img.Dispose()
    $out = [KinoxIconGen]::RenderVariant($master, $sz, 0.22, $false, 0.90)
    $out.Save($_.FullName, [System.Drawing.Imaging.ImageFormat]::Png); $out.Dispose()
}

# 3. iOS AppIcon
Get-ChildItem (Join-Path $root "app\ios\Runner\Assets.xcassets\AppIcon.appiconset\Icon-App-*.png") | ForEach-Object {
    $img = [System.Drawing.Image]::FromFile($_.FullName); $sz = $img.Width; $img.Dispose()
    $out = [KinoxIconGen]::RenderVariant($master, $sz, 0.0, $false, 1.0)
    $out.Save($_.FullName, [System.Drawing.Imaging.ImageFormat]::Png); $out.Dispose()
}

# 4. Android mipmaps
Get-ChildItem (Join-Path $root "app\android\app\src\main\res\mipmap-*\ic_launcher*.png") | ForEach-Object {
    $img = [System.Drawing.Image]::FromFile($_.FullName); $sz = $img.Width; $img.Dispose()
    if ($_.Name -eq "ic_launcher_foreground.png") {
        $out = [KinoxIconGen]::RenderScaledCentered($transSym, $sz, 0.66)
    } elseif ($_.Name -eq "ic_launcher_monochrome.png") {
        $out = [KinoxIconGen]::RenderScaledCentered($monoSym, $sz, 0.66)
    } elseif ($_.Name -eq "ic_launcher_round.png") {
        $out = [KinoxIconGen]::RenderVariant($master, $sz, 0.0, $true, 1.0)
    } else {
        $out = [KinoxIconGen]::RenderVariant($master, $sz, 0.20, $false, 1.0)
    }
    $out.Save($_.FullName, [System.Drawing.Imaging.ImageFormat]::Png); $out.Dispose()
}

# 5. Web public icons & favicons
[KinoxIconGen]::SaveMultiResIco($master, @(16, 32, 48), (Join-Path $root "web\public\favicon.ico"), 0.18)
foreach ($entry in @(
    @{ Path = "web\public\favicon-32x32.png"; Size = 32; Corner = 0.18 },
    @{ Path = "web\public\apple-touch-icon.png"; Size = 180; Corner = 0.0 },
    @{ Path = "web\public\icons\icon-192.png"; Size = 192; Corner = 0.18 },
    @{ Path = "web\public\icons\icon-512.png"; Size = 512; Corner = 0.18 },
    @{ Path = "web\public\icons\icon-maskable-192.png"; Size = 192; Corner = 0.0 },
    @{ Path = "web\public\icons\icon-maskable-512.png"; Size = 512; Corner = 0.0 }
)) {
    $out = [KinoxIconGen]::RenderVariant($master, $entry.Size, $entry.Corner, $false, 1.0)
    $out.Save((Join-Path $root $entry.Path), [System.Drawing.Imaging.ImageFormat]::Png); $out.Dispose()
}

$master.Dispose(); $transSym.Dispose(); $monoSym.Dispose()
Write-Output "Generated KINOX icons for Windows, macOS, iOS, Android, and Web!"
