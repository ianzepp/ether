#!/bin/bash
# Rebuild the bundled terrain and road layers from public data using GDAL.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/Resources"
mkdir -p "$dest"
scratch=${1:-$(mktemp -d)}
cd "$scratch"
for tile in n36w084 n36w083 n36w082; do
    if ! test -s "$tile.tif"; then
        curl -fLsS --retry 3 "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1/TIFF/current/$tile/USGS_1_$tile.tif" -o "$tile.tif"
    fi
done
bounds=(-83.43 35.02 -81.67 35.98)
gdalbuildvrt -q dem.vrt n36w08{2,3,4}.tif
gdalwarp -overwrite -q -te "${bounds[@]}" -ts 1536 1024 -r average -ot Int16 -of ENVI dem.vrt elevation.bin
cp elevation.bin "$dest/elevation.bin"
roads=tl_2024_37_prisecroads.zip
test -s "$roads" || curl -fsSL --retry 3 "https://www2.census.gov/geo/tiger/TIGER2024/PRISECROADS/$roads" -o "$roads"
gdal_rasterize -q -ot Byte -init 0 -burn 123 -where "RTTYP IN ('I','U','S')" -te "${bounds[@]}" -ts 3072 2048 -of GTiff "/vsizip/$PWD/$roads" roads.tif
gdal_rasterize -q -burn 255 -where "RTTYP='I'" "/vsizip/$PWD/$roads" roads.tif
gdal_translate -q -of ENVI roads.tif roads.bin
cp roads.bin "$dest/roads.bin"
test -s counties.zip || curl -fsSL --retry 3 https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_county_500k.zip -o counties.zip
ogr2ogr -f GeoJSON -overwrite -where "STATEFP='37'" -simplify 0.002 -clipsrc "${bounds[@]}" clipped.geojson "/vsizip/$PWD/counties.zip"
python3 "$dest/../Tools/counties.py" clipped.geojson "$dest/Counties.json"
