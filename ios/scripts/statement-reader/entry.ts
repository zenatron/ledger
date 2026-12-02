/**
 * The web's PDF statement parser, for the app. The phone pulls positioned text
 * out of the PDF with PDFKit and hands it here, through JavaScriptCore, so the
 * rows it finds are the very rows the browser would find — and, as on the web,
 * the statement itself never leaves the device. Built by build.sh.
 */
import { extractStatementRows, rowsToCsv } from '../../../src/lib/domain/reconcile/parse-pdf';
import type { TextItem } from '../../../src/lib/domain/bill/extract';

import type { PdfRow } from '../../../src/lib/domain/reconcile/parse-pdf';

const g = globalThis as unknown as {
	readStatement: (json: string) => string;
	statementCsv: (json: string) => string;
};

/** Positioned text runs → the rows found, and them as the CSV the server takes. */
g.readStatement = (json: string) => {
	const items = JSON.parse(json) as TextItem[];
	const extraction = extractStatementRows(items);
	return JSON.stringify({ ...extraction, csv: rowsToCsv(extraction.rows) });
};

/** Rows a person accepted (from a scanned statement) → the same CSV. */
g.statementCsv = (json: string) => rowsToCsv(JSON.parse(json) as PdfRow[]);
