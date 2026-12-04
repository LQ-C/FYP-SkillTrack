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

export function purchasedOffering(purchased: string | null, profile?: string) {
  const offerings = mentorOfferings(purchased ?? profile ?? "");
  return offerings.length === 1 ? offerings[0] : undefined;
}
