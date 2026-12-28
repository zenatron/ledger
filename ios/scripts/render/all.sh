#!/bin/bash
# Renders every object in the app into Resources/Objects.xcassets.
# Usage: all.sh <python with bpy> [pails|harmony|objects|stacks|home|activity|plan|settings|desk ...]   (setup: see pails.py)
# Colours match ColorSwatches.accents, levels match PailImage.levels.
set -euo pipefail
cd "$(dirname "$0")"
py=$1; shift
sets=${*:-pails harmony objects stacks home activity plan settings desk}
out=$(mktemp -d)
for s in $sets; do
	q=75
	case $s in
	pails) a=(C9700A,FF375F,0D9E3A,0A84FF,BF5AF2,FF453A,1795A9,A0860C,B4472B,6E6A61 0,10,25,40,55,70,85,100 480 128) p=pail- ;;
	harmony) a=("" 540 192) p=harmony- ;;
	objects) a=("" 540 192) p= ;;
	stacks) a=("" 360 192) p=stack- ;;
	home) a=("" 540 192) p= ;;
	activity) a=(scale,tubes,pins,cursor,clip) p= ;;
	plan) a=("") p= q=60 ;;
	settings) a=("") p= ;;
	desk) a=("" 720 160) p=desk- ;;
	*) echo "No set called $s"; exit 1 ;;
	esac
	"$py" $s.py "$out/$s" "${a[@]}" > "$out/$s.log" 2>&1 || { tail -20 "$out/$s.log"; exit 1; }
	for f in "$out/$s"/*.png; do
		n=$p$(basename "$f" .png)
		cat=../../Ledger/Resources/Objects.xcassets
		# The widget is its own bundle, and carries its own coins.
		case $n in desk-coins-*) n=${n#desk-} cat=../../LedgerWidget/Widget.xcassets ;; esac
		d=$cat/$n.imageset
		mkdir -p "$d"
		sips -s format heic -s formatOptions $q "$f" --out "$d/$n.heic" > /dev/null
		echo "{\"images\":[{\"filename\":\"$n.heic\",\"idiom\":\"universal\"}],\"info\":{\"author\":\"xcode\",\"version\":1}}" > "$d/Contents.json"
	done
done
# A sealed envelope is the widget's "behind Face ID".
cp -R ../../Ledger/Resources/Objects.xcassets/envelope-sealed.imageset ../../LedgerWidget/Widget.xcassets/
cat=../../Ledger/Resources/Objects.xcassets
echo '{"info":{"author":"xcode","version":1}}' > "$cat/Contents.json"
echo "$(ls -d "$cat"/*.imageset | wc -l | tr -d ' ') pictures, $(du -sh "$cat" | cut -f1)"
