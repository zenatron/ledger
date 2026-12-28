#!/bin/bash
# desk-catalog.sh <dir of desk.py's pictures>: files them as HEIC; the coin dishes go to the widget.
set -euo pipefail
cd "$(dirname "$0")"
add() { # <png> <catalog> <name>
	mkdir -p "$2/$3.imageset"
	sips -s format heic -s formatOptions 75 "$1" --out "$2/$3.imageset/$3.heic" > /dev/null
	echo "{\"images\":[{\"filename\":\"$3.heic\",\"idiom\":\"universal\"}],\"info\":{\"author\":\"xcode\",\"version\":1}}" > "$2/$3.imageset/Contents.json"
}
for f in "$1"/*.png; do
	n=$(basename "$f" .png)
	case $n in
	coins-*) add "$f" ../../LedgerWidget/Widget.xcassets "$n" ;;
	*) add "$f" ../../Ledger/Resources/Objects.xcassets "desk-$n" ;;
	esac
done
# A sealed envelope is the widget's "behind Face ID".
cp -R ../../Ledger/Resources/Objects.xcassets/envelope-sealed.imageset ../../LedgerWidget/Widget.xcassets/
[ -d ../../LedgerWidget/Widget.xcassets ] && echo '{"info":{"author":"xcode","version":1}}' > ../../LedgerWidget/Widget.xcassets/Contents.json
