import assert from 'node:assert/strict';
import test from 'node:test';
import { levels, mentorOfferings, purchasedOffering } from '../functions/recommend-next-mentors/progression.ts';

test('recorded purchase determines progression even if the mentor changes offerings', () => {
  const purchase = purchasedOffering('Flutter - Beginner', 'Databases - Advanced');
  assert.deepEqual(purchase, { skill: 'Flutter', level: 'beginner' });
  assert.equal(levels[levels.indexOf(purchase.level) + 1], 'intermediate');
  assert.equal(purchasedOffering('unstructured', 'Databases - Advanced'), undefined);
});

test('legacy purchases only infer an unambiguous profile offering', () => {
  const skills = 'Flutter – Beginner; flutter: Beginner; Flutter - Intermediate; unstructured';
  assert.deepEqual(mentorOfferings(skills).map(item => item.level), ['beginner', 'intermediate']);
  assert.equal(purchasedOffering(null, skills), undefined);
  assert.equal(purchasedOffering(null), undefined);
  assert.deepEqual(purchasedOffering(null, 'Databases - Advanced'), { skill: 'Databases', level: 'advanced' });
});
