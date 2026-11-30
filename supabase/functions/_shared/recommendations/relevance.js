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
  // Count objective words once, via the canonical concept.
  let subject = text;
  for (const key of objectives) {
    subject = subject.replace(phrase(rules.objectives[key]), " ");
  }
  const tokens = [
    ...new Set(
      subject.split(/ +/).filter((t) => t.length >= 3 && !ignored.has(t)),
    ),
  ].sort().slice(0, 96);
  return {
    technologies,
    objectives,
    tokens,
    transferable: phrase(rules.transferable).test(text),
  };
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
  const techMatch = overlap(query.technologies, all.technologies);
  const oppositeReact = (a, b) =>
    query.technologies.includes(a) && !query.technologies.includes(b) &&
    primary.technologies.includes(b) && !primary.technologies.includes(a);
  if (
    !title.transferable &&
    (oppositeReact("react", "react native") ||
      oppositeReact("react native", "react"))
  ) return null;

  const dominant = title.objectives.length
    ? title.objectives
    : primary.objectives;
  const conflict = query.objectives.length > 0 && dominant.length > 0 &&
    !overlap(query.objectives, dominant);
  const hits = query.tokens.filter((t) => primary.tokens.includes(t)).length;
  const subject = coverage(query.tokens, primary.tokens);
  const generalIntent =
    (primary.technologies.length === 0 || title.transferable) &&
    query.objectives.some((o) =>
      o !== "setup" && primary.objectives.includes(o)
    );
  if (
    !conflict && overlap(query.objectives, all.objectives) &&
    (techMatch || hits > 0 || generalIntent)
  ) {
    const intent =
      keywordWeight * coverage(query.objectives, primary.objectives) +
      (1 - keywordWeight) * coverage(query.objectives, all.objectives);
    return intent * (techMatch || hits > 0 ? 1 : 0.75);
  }
  // A conflicting main objective needs corroboration beyond a single word.
  if (hits >= 2 || (!conflict && hits === 1 && (techMatch || subject === 1))) {
    if (conflict) return subject * 0.5;
    return subject * (techMatch ? 1 : 0.8);
  }
  return null;
}
