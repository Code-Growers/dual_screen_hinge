import { expect, test } from '@playwright/test';

test('docs load with responsive navigation and interactive simulator', async ({ page }) => {
  await page.goto('');
  await expect(page.getByRole('heading', { name: 'iPhone Duo APIs for Flutter', level: 1, exact: true })).toBeVisible();
  await expect(page.getByRole('navigation', { name: 'Primary navigation' })).toBeVisible();

  const slider = page.getByRole('slider');
  await slider.fill('45');
  await expect(page.getByText('45° · halfOpened')).toBeVisible();
  await expect(page.getByText(/"hingeAngle": 45/)).toBeVisible();

  // The page keeps its styles after the client code has started.
  await expect(page.locator('.hinge-brand img')).toHaveCSS('object-fit', 'contain');
  await expect(page.locator('.sidebar')).toHaveCSS('font-size', '14px');
  await expect(page.locator('.sim-stage')).toHaveCSS('display', 'flex');
});

test('dark mode and guide routes work under the GitHub Pages base path', async ({ page }) => {
  await page.goto('guides/getting-started');
  await expect(page.getByRole('heading', { name: 'Getting started' })).toBeVisible();
  await page.getByRole('button', { name: /theme/i }).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', /dark|light/);
});

test('the links of a page to its own sections stay on the page', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.goto('guides/getting-started/');
  await page.getByRole('link', { name: 'Listen', exact: true }).click();
  await expect(page).toHaveURL(/\/dual_screen_hinge\/guides\/getting-started\/#listen$/);
  await expect(page.locator('#listen')).toBeInViewport();
});

test('every link inside the site leads to a page', async ({ page, request }) => {
  const origin = new URL(test.info().project.use.baseURL!).origin;
  const waiting = [test.info().project.use.baseURL!];
  const seen = new Set(waiting);
  const broken: string[] = [];
  while (waiting.length > 0) {
    const address = waiting.pop()!;
    const answer = await request.get(address);
    if (!answer.ok()) broken.push(`${answer.status()} ${address}`);
    if (!answer.ok() || !answer.headers()['content-type']?.includes('html')) continue;
    const links = await page.evaluate(
      ([html, url]) => {
        const parsed = new DOMParser().parseFromString(html, 'text/html');
        const base = new URL(parsed.querySelector('base')?.getAttribute('href') ?? '', url);
        return [...parsed.querySelectorAll('a[href]')].map((a) => new URL(a.getAttribute('href')!, base).href);
      },
      [await answer.text(), answer.url()],
    );
    for (const link of links.map((link) => link.split('#')[0])) {
      if (!link.startsWith(origin) || seen.has(link)) continue;
      seen.add(link);
      waiting.push(link);
    }
  }
  expect(broken).toEqual([]);
  expect(seen.size).toBeGreaterThan(12);
});
