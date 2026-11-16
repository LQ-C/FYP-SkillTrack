// Ranking-only evidence. Do not use this to change indexed text or analysis labels.
import rules from "./relevance_rules.json" with { type: "json" };
export { rules as RELEVANCE_RULES };
const phrase = (pattern) => new RegExp(`(^| )(${pattern})(?= |$)`, "g");
const overlap = (a, b) => a.some((value) => b.includes(value));
const coverage = (wanted, found) =>
  wanted.length
    ? wanted.filter((value) => found.includes(value)).length / wanted.length
    : 0;
export function focusedSignals(value) {
  let text = String(value ?? "").slice(0, 6000).normalize("NFKC")
    .toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
  for (const [pattern, replacement] of rules.aliases) {
    text = text.replace(phrase(pattern), `$1${replacement}`);
  }
  const technologies = rules.technologies.filter((term) =>
    phrase(term).test(
      term === "react" ? text.replaceAll("react native", "") : text,
    )
  ).sort();
  const objectives = Object.entries(rules.objectives)
    .filter(([, pattern]) => phrase(pattern).test(text)).map(([term]) => term)
    .sort();
  const ignored = new Set([
    ...rules.stopwords,
    ...technologies.flatMap((t) => t.split(" ")),
  ]);
  const tokens = [
    ...new Set(
      text.split(/ +/).filter((t) => t.length >= 3 && !ignored.has(t)),
    ),
  ].sort().slice(0, 96);
  return { technologies, objectives, tokens };
}
export function focusedScore(query, resource, keywordWeight) {
  const title = focusedSignals(resource.title);
  const primary = focusedSignals(
    [resource.title, resource.summary ?? resource.description].filter(Boolean)
      .join(" "),
  );
  const all = focusedSignals(
    [
      resource.title,
      resource.summary ?? resource.description,
      ...(resource.keywords ?? []),
    ].filter(Boolean).join(" "),
  );
  // Tags/categories never supply evidence. Technology alone is insufficient.
  if (
    query.technologies.length && !overlap(query.technologies, all.technologies)
  ) return null;
  // React Native is a separate platform even when both use JavaScript.
  if (
    (query.technologies.includes("react native") &&
      all.technologies.includes("react") &&
      !all.technologies.includes("react native")) ||
    (query.technologies.includes("react") &&
      all.technologies.includes("react native") &&
      !all.technologies.includes("react"))
  ) return null;
  if (query.objectives.length) {
    // An explicit title objective wins over incidental prerequisites in keywords.
    const dominant = title.objectives.length
      ? title.objectives
      : primary.objectives;
    if (dominant.length && !overlap(query.objectives, dominant)) return null;
    if (!overlap(query.objectives, all.objectives)) return null;
    return keywordWeight * coverage(query.objectives, primary.objectives) +
      (1 - keywordWeight) * coverage(query.objectives, all.objectives);
  }
  if (!overlap(query.tokens, all.tokens)) return null;
  return keywordWeight * coverage(query.tokens, primary.tokens) +
    (1 - keywordWeight) * coverage(query.tokens, all.tokens);
}
