import { expect, test } from '@playwright/test';

// `playwright test` exits non-zero when it finds no tests, so {{PROJECT}} ships with
// one. It asserts the app serves something at the root, against whatever
// PLAYWRIGHT_BASE_URL points at.
test('the app responds at the root', async ({ page }) => {
  const response = await page.goto('/');
  expect(response?.status()).toBeLessThan(400);
});
