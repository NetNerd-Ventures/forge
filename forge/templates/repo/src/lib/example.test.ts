import { describe, expect, it } from 'vitest';

// `vitest run` exits non-zero when it finds no tests at all, so {{PROJECT}} ships
// with one. Replace it with a real test rather than deleting it.
describe('{{PROJECT}}', () => {
  it('runs its test suite', () => {
    expect(true).toBe(true);
  });
});
