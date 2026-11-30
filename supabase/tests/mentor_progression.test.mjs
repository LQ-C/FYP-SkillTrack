import assert from 'node:assert/strict';
import test from 'node:test';
import { inferBookedOffering, levels, mentorOfferings } from '../functions/recommend-next-mentors/progression.ts';

test('mentor offerings distinguish the previous level and deduplicate equivalent entries', () => {
  const skills = 'Flutter – Beginner; flutter: Beginner; Flutter - Intermediate; unstructured';
  assert.deepEqual(mentorOfferings(skills).map(item => item.level), ['beginner', 'intermediate']);
  assert.equal(inferBookedOffering(skills, 'Flutter'), undefined);
  const booked = inferBookedOffering(skills, 'Review FLUTTER beginner');
  assert.equal(levels[levels.indexOf(booked.level) + 1], 'intermediate');
});

test('mentor progression needs a supported offering and disambiguates different topics', () => {
  const skills = 'UI Design - Beginner\nDatabases - Advanced';
  assert.equal(inferBookedOffering(skills, 'Please help'), undefined);
  assert.deepEqual(inferBookedOffering(skills, 'Databases'), { skill: 'Databases', level: 'advanced' });
  assert.equal(inferBookedOffering('Databases', 'Databases'), undefined);
});
