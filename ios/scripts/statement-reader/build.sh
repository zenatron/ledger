#!/bin/zsh
# Rebuild Ledger/Resources/statement-reader.js from the web's parser.
# Run after changing src/lib/domain/reconcile/parse-pdf.ts; the output is committed.
set -euo pipefail
cd "$(dirname "$0")"
bun build entry.ts --target=browser --format=iife --minify \
  --outfile ../../Ledger/Resources/statement-reader.js
echo "Wrote Ledger/Resources/statement-reader.js"
