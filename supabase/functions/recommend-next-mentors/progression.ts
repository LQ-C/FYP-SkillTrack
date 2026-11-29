export const levels = ["beginner", "intermediate", "advanced"] as const;
type Level = typeof levels[number];

export function normalizeSkill(skill: string): string {
  return skill.normalize("NFKC").toLowerCase()
    .replace(/[^\p{L}\p{N}+#]+/gu, " ").trim();
}

export function mentorOfferings(expertise: string) {
  const unique = new Map<string, { skill: string; level: Level }>();
  for (const item of expertise.split(/[\n;]+/)) {
    const match = item.match(/^\s*(.{2,100}?)\s*[-–—:]\s*(beginner|intermediate|advanced)\s*$/i);
    if (!match) continue;
    const skill = match[1].trim();
    const level = match[2].toLowerCase() as Level;
    const key = normalizeSkill(skill);
    if (key.length >= 2) unique.set(`${key}:${level}`, { skill, level });
  }
  return [...unique.values()];
}

export function inferBookedOffering(expertise: string, bookingMessage: string) {
  const offerings = mentorOfferings(expertise);
  if (offerings.length <= 1) return offerings[0];
  const message = ` ${normalizeSkill(bookingMessage)} `;
  const matching = offerings.filter(({ skill }) =>
    message.includes(` ${normalizeSkill(skill)} `)
  );
  const levelMatches = matching.filter(({ level }) => message.includes(` ${level} `));
  if (levelMatches.length === 1) return levelMatches[0];
  return matching.length === 1 ? matching[0] : undefined;
}
