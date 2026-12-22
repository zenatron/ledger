/**
 * Renders the iOS app icon (1024², full bleed — iOS applies its own mask).
 * The web icon's coin-with-a-slot, set in the app's paper palette: espresso
 * ink on cream, with a dark variant for the iOS dark home screen.
 * Run from the repo root: bun ios/scripts/gen-icon.ts
 */
import sharp from 'sharp';

function svg(bg: string, ink: string): string {
	const s = 1024;
	const c = s / 2;
	const r = s * 0.27;
	const w = s * 0.06;
	return `<svg xmlns="http://www.w3.org/2000/svg" width="${s}" height="${s}">
	<rect width="${s}" height="${s}" fill="${bg}"/>
	<circle cx="${c}" cy="${c}" r="${r}" fill="none" stroke="${ink}" stroke-width="${w}"/>
	<line x1="${c}" y1="${c - r * 0.55}" x2="${c}" y2="${c + r * 0.55}" stroke="${ink}" stroke-width="${w}" stroke-linecap="round"/>
</svg>`;
}

const dir = 'ios/Ledger/Resources/Assets.xcassets/AppIcon.appiconset';
await sharp(Buffer.from(svg('#F7F3EA', '#281E16')))
	.png()
	.toFile(`${dir}/icon-light.png`);
await sharp(Buffer.from(svg('#15110C', '#E4A249')))
	.png()
	.toFile(`${dir}/icon-dark.png`);
console.log('wrote icons');
