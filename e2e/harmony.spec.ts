import { expect, test, type Page } from '@playwright/test';
import postgres from 'postgres';
import { E2E_DATABASE_URL } from '../playwright.config';
import { createWorkspace, loginAs, waitForHydration } from './helpers';

/**
 * The Harmony palette against canned replies. What a model says is the server's
 * business; this is what the browser does with it: a conversation, and changes
 * that happen once, only when confirmed.
 */

/** Free-text follow-ups are only offered when a model is connected. */
async function connectModel(slug: string) {
	const sql = postgres(E2E_DATABASE_URL);
	await sql`update workspace set ai_mode = 'local', ai_endpoint = 'http://127.0.0.1:1', ai_model = 'none' where slug = ${slug}`;
	await sql.end();
}

const card = (id: string, title: string, confirmLabel: string, destructive = false) => ({
	id,
	tool: 'example',
	args: { id },
	title,
	lines: [{ label: 'Amount', value: '$210.00' }],
	destructive,
	confirmLabel
});

async function openPalette(page: Page) {
	const input = page.getByRole('textbox', { name: 'Ask Harmony' });
	await expect(async () => {
		if (!(await input.isVisible())) {
			await page.getByRole('button', { name: 'Ask Harmony' }).first().click();
		}
		await expect(input).toBeVisible({ timeout: 1000 });
	}).toPass({ timeout: 15_000 });
	return input;
}

test('harmony: follow-ups, confirmed changes and cancel', async ({ browser }) => {
	const page = await loginAs(browser, 'alice');
	const slug = await createWorkspace(page, `PW Harmony ${Date.now()}`);
	await connectModel(slug);

	const asked: { query: string; history?: { role: string; text: string }[] }[] = [];
	const executed: { intent: string; args: { id: string } }[] = [];
	let failOnce = true;
	let release: () => void = () => {};

	await page.route(`**/w/${slug}/intelligence`, async (route) => {
		const body = route.request().postDataJSON();
		asked.push(body);
		if (body.query === 'slow one') await new Promise<void>((r) => (release = r));
		const json =
			body.query === 'approve both'
				? {
						intent: 'answer',
						via: 'model',
						answer: 'Two <b>changes</b> ready.',
						actions: [
							card('a', 'Approve chair', 'Approve'),
							card('b', 'Delete gym', 'Delete', true)
						]
					}
				: {
						intent: 'answer',
						answer: 'First line.\nSecond line.',
						sources: [{ tool: 'example', label: 'Purchases this month' }]
					};
		await route.fulfill({ json }).catch(() => {});
	});
	await page.route(`**/w/${slug}/intelligence/execute`, async (route) => {
		const { proposal } = route.request().postDataJSON();
		executed.push(proposal);
		await new Promise((r) => setTimeout(r, 300));
		const fail = proposal.args.id === 'b' && failOnce;
		if (fail) failOnce = false;
		await route.fulfill({
			json: fail
				? { intent: 'tool', isError: true, answer: 'It changed a moment ago.' }
				: { intent: 'tool', answer: `Done ${proposal.args.id}.` }
		});
	});

	await page.goto(`/w/${slug}`);
	await waitForHydration(page);
	const input = await openPalette(page);

	await input.fill('what did we buy');
	await input.press('Enter');
	await expect(page.getByText('Looked at: Purchases this month')).toBeVisible();

	await input.fill('approve both');
	await input.press('Enter');
	// Model text stays text.
	await expect(page.getByText('Two <b>changes</b> ready.')).toBeVisible();
	await expect(page.getByText('what did we buy')).toBeVisible();
	expect(asked[1].history).toEqual([
		{ role: 'user', text: 'what did we buy' },
		{ role: 'assistant', text: 'First line.\nSecond line.' }
	]);
	expect(executed).toHaveLength(0);

	await page.getByRole('button', { name: 'Approve', exact: true }).dblclick();
	await expect(page.getByText('Done a.')).toBeVisible();
	expect(executed).toHaveLength(1);
	expect(executed[0]).toEqual({ intent: 'tool', tool: 'example', args: { id: 'a' } });
	await expect(input).toBeFocused();

	await page.getByRole('button', { name: 'Delete', exact: true }).click();
	await expect(page.getByText('It changed a moment ago.')).toBeVisible();
	await page.getByRole('button', { name: 'Try again' }).click();
	await expect(page.getByText('Done b.')).toBeVisible();
	expect(executed).toHaveLength(3);

	// Escape stops a wait and hands the question back, without closing.
	await input.fill('slow one');
	await input.press('Enter');
	await expect(page.getByRole('button', { name: 'Cancel' })).toBeVisible();
	await input.press('Escape');
	await expect(input).toHaveValue('slow one');
	release();
	await expect(page.getByRole('article')).toHaveCount(2);

	await page.getByRole('button', { name: 'Start over' }).click();
	await expect(page.getByRole('article')).toHaveCount(0);
	await input.press('Escape');
	await expect(page.getByRole('dialog')).toHaveCount(0);
});
