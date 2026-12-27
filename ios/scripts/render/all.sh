#!/bin/bash
# Renders every object in the app into Resources/Objects.xcassets.
# Usage: all.sh <python with bpy> [pails|harmony|objects|stacks ...]   (setup: see pails.py)
# Colours match ColorSwatches.accents, levels match PailImage.levels.
set -euo pipefail
cd "$(dirname "$0")"
py=$1; shift
sets=${*:-pails harmony objects stacks}
out=$(mktemp -d)
for s in $sets; do
	case $s in
	pails) a=(C9700A,FF375F,0D9E3A,0A84FF,BF5AF2,FF453A,1795A9,A0860C,B4472B,6E6A61 0,10,25,40,55,70,85,100 480 128) p=pail- ;;
	harmony) a=("" 540 192) p=harmony- ;;
	objects) a=("" 540 192) p= ;;
	stacks) a=("" 360 192) p=stack- ;;
	esac
	"$py" $s.py "$out/$s" "${a[@]}" > "$out/$s.log" 2>&1 || { tail -20 "$out/$s.log"; exit 1; }
	for f in "$out/$s"/*.png; do
		n=$p$(basename "$f" .png)
		d=../../Ledger/Resources/Objects.xcassets/$n.imageset
		mkdir -p "$d"
		sips -s format heic -s formatOptions 75 "$f" --out "$d/$n.heic" > /dev/null
		echo "{\"images\":[{\"filename\":\"$n.heic\",\"idiom\":\"universal\"}],\"info\":{\"author\":\"xcode\",\"version\":1}}" > "$d/Contents.json"
	done
done
cat=../../Ledger/Resources/Objects.xcassets
echo '{"info":{"author":"xcode","version":1}}' > "$cat/Contents.json"
echo "$(ls -d "$cat"/*.imageset | wc -l | tr -d ' ') pictures, $(du -sh "$cat" | cut -f1)"
