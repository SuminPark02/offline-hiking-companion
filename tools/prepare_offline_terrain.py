"""Build a local XYZ terrain basemap from public Mapzen elevation data (not map tiles).

Requires numpy and Pillow. Network is used only while preparing the app, never at runtime.
The fixed bounds cover the bundled Ganwolsan/Sinbulsan trails with a margin.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import io
import json
import math
from pathlib import Path
import urllib.request

import numpy as np
from PIL import Image

BOUNDS = (35.48, 128.975, 35.595, 129.12)  # south, west, north, east
SOURCE_Z = 13
MAP_ID = "yeongnam-alps-terrain-v2"
ATTRIBUTION = "Mapzen Terrain Tiles · SRTM/GMTED2010 terrain data courtesy of the U.S. Geological Survey"


def tile_xy(lat, lon, zoom):
    n = 2 ** zoom
    return (lon + 180) / 360 * n, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n


def tile_range(zoom):
    south, west, north, east = BOUNDS
    x0, y0 = tile_xy(north, west, zoom)
    x1, y1 = tile_xy(south, east, zoom)
    return math.floor(x0), math.floor(y0), math.floor(x1), math.floor(y1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1] / "native/Sources/HikingOfflineMaps/OfflineTerrain")
    parser.add_argument("--cache", type=Path, default=Path("/tmp/offline-hiking-terrain-source"))
    args = parser.parse_args()
    if (args.output / "manifest.json").exists():
        parser.error("output already exists; use a fresh directory to rebuild")
    args.cache.mkdir(parents=True, exist_ok=True)
    x0, y0, x1, y1 = tile_range(SOURCE_Z)
    # Include low-zoom edge tiles and a gradient margin so seams have valid DEM data.
    lo_x, lo_y, hi_x, hi_y = tile_range(11)
    x0, y0 = min(x0, lo_x * 4) - 1, min(y0, lo_y * 4) - 1
    x1, y1 = max(x1, (hi_x + 1) * 4 - 1) + 1, max(y1, (hi_y + 1) * 4 - 1) + 1
    dem = np.empty(((y1-y0+1)*256, (x1-x0+1)*256), dtype=np.float32)
    sources = []
    for y in range(y0, y1+1):
        for x in range(x0, x1+1):
            url = f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{SOURCE_Z}/{x}/{y}.png"
            cache = args.cache / f"{SOURCE_Z}-{x}-{y}.png"
            if not cache.exists():
                request = urllib.request.Request(url, headers={"User-Agent": "OfflineHikingTerrainBuilder/1.0"})
                with urllib.request.urlopen(request, timeout=30) as response:
                    data = response.read(2_000_001)
                if len(data) > 2_000_000:
                    raise ValueError("source tile too large")
                cache.write_bytes(data)
            data = cache.read_bytes()
            with Image.open(io.BytesIO(data)) as image:
                if image.size != (256, 256):
                    raise ValueError("expected 256px elevation tile")
                rgb = np.asarray(image.convert("RGB"), dtype=np.float32)
            elevation = rgb[...,0]*256 + rgb[...,1] + rgb[...,2]/256 - 32768
            if not np.isfinite(elevation).all() or elevation.min() < -500 or elevation.max() > 3000:
                raise ValueError("unexpected regional elevation")
            dem[(y-y0)*256:(y-y0+1)*256, (x-x0)*256:(x-x0+1)*256] = elevation
            sources.append({"url": url, "sha256": hashlib.sha256(data).hexdigest()})
        print(f"Elevation source row {y-y0+1}/{y1-y0+1}", flush=True)
    image = Image.fromarray(dem)
    args.output.mkdir(parents=True, exist_ok=True)
    tiles = []
    for zoom in range(11, 16):
        xa, ya, xb, yb = tile_range(zoom)
        ratio = 2 ** (SOURCE_Z - zoom)
        for y in range(ya, yb+1):
            latitude = math.degrees(math.atan(math.sinh(math.pi * (1-2*(y+0.5)/2**zoom))))
            meters_per_pixel = 40075016.686 * math.cos(math.radians(latitude)) / (256*2**zoom)
            for x in range(xa, xb+1):
                left, top = (x*ratio-x0)*256, (y*ratio-y0)*256
                # Two-pixel border for derivatives; crop it after rendering.
                region = image.resize((260, 260), Image.Resampling.BILINEAR,
                                      box=(left-2*ratio, top-2*ratio, left+258*ratio, top+258*ratio))
                heights = np.asarray(region)
                dy, dx = np.gradient(heights, meters_per_pixel)
                light = (-dx*0.5 + dy*0.5 + 0.7071) / np.sqrt(dx*dx+dy*dy+1)
                shade = np.clip(0.82 + light*0.20, 0.66, 1.03)
                h = np.clip(heights/1300, 0, 1)[...,None]
                base = (np.array([225,235,211])*(1-h) + np.array([233,225,201])*h) * shade[...,None]
                gy, gx = np.gradient(heights)
                gradient = np.maximum(np.hypot(gx, gy), 0.01)
                # 50m contours, stronger 100m index lines. Upsampling adds no DEM detail.
                if zoom >= 12:
                    minor = np.minimum(heights % 50, 50-heights % 50) / gradient
                    major = np.minimum(heights % 100, 100-heights % 100) / gradient
                    alpha = np.maximum(np.clip(0.85-minor, 0, 0.45), np.clip(1.1-major, 0, 0.65))[...,None]
                    base = base*(1-alpha) + np.array([132,142,109])*alpha
                rendered = Image.fromarray(np.clip(base[2:-2,2:-2],0,255).astype(np.uint8))
                path = args.output / str(zoom) / str(x) / f"{y}.png"
                path.parent.mkdir(parents=True, exist_ok=True)
                rendered.quantize(colors=64, dither=Image.Dither.NONE).save(path, optimize=True)
                tiles.append({"z":zoom,"x":x,"y":y,"sha256":hashlib.sha256(path.read_bytes()).hexdigest()})
        print(f"Zoom {zoom}: {(xb-xa+1)*(yb-ya+1)} tiles", flush=True)
    manifest = {"id":MAP_ID,"title":"간월산·신불산 지형도","attribution":ATTRIBUTION,
                "minZoom":11,"maxZoom":15,"south":BOUNDS[0],"west":BOUNDS[1],"north":BOUNDS[2],"east":BOUNDS[3],"tiles":tiles}
    (args.output / "manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
    provenance = {"accessedAt":datetime.now(timezone.utc).isoformat(),"sourceZoom":SOURCE_Z,
                  "registry":"https://registry.opendata.aws/terrain-tiles/",
                  "attributionURL":"https://github.com/tilezen/joerd/blob/master/docs/attribution.md",
                  "attribution":ATTRIBUTION,"sources":sources,
                  "note":"Real DEM shaded relief and derived 50m contours; no roads, buildings, imagery or invented terrain. Higher zooms resample the source DEM; not survey-grade elevation."}
    (args.output / "provenance.json").write_text(json.dumps(provenance,ensure_ascii=False,indent=2)+"\n")
    print(f"Complete: {len(tiles)} tiles, {sum(p.stat().st_size for p in args.output.rglob('*') if p.is_file())/1_000_000:.1f} MB",flush=True)


if __name__ == "__main__":
    main()
