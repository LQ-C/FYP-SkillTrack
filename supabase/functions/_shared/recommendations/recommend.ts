import {
  buildTaskText,
  DEFAULT_CONFIG,
  querySignals,
  RecommendationError,
} from "./semantic.js";
import { type Embedder, withEmbeddingDeadline } from "./indexer.ts";
export type RequestMode = "automatic" | "manual";

export type TaskContext = {
  title: string;
  description: string;
  checklist_text?: string;
  is_stalled: boolean;
  source_version: string;
};
export type Recommendation = {
  resource_id: string;
  title: string;
  summary: string | null;
  resource_type: string;
  source_version: string;
  resource_updated_at: string;
};
export interface RecommendationStore {
  loadTask(
    taskId: string,
    userId: string,
    mode?: RequestMode,
  ): Promise<TaskContext | null>;
  visibleIds(taskId: string, userId: string): Promise<string[]>;
  search(
    taskId: string,
    userId: string,
    task: TaskContext,
    ids: string[],
    embedding: number[],
    query: ReturnType<typeof querySignals>,
    config: typeof DEFAULT_CONFIG,
    mode?: RequestMode,
  ): Promise<Recommendation[]>;
  visibleDetails(
    taskId: string,
    userId: string,
    ids: string[],
  ): Promise<
    {
      id: string;
      title: string;
      summary: string | null;
      kind: string;
      updated_at: string;
      mentor_id?: string;
      mentor_name?: string;
      has_access?: boolean;
    }[]
  >;
}
export async function recommendForTask(
  deps: {
    userId: string;
    store: RecommendationStore;
    getEmbedder: () => Embedder;
    config?: typeof DEFAULT_CONFIG;
    embeddingTimeoutMs?: number;
  },
  taskId: string,
  mode: RequestMode = "automatic",
  claimedVersion?: string,
) {
  const task = await deps.store.loadTask(taskId, deps.userId, mode);
  if (!task) throw new RecommendationError(404, "task_not_found");
  if (mode === "automatic" && !task.is_stalled) {
    return ({ status: "not_stalled", recommendations: [] });
  }
  if (claimedVersion !== undefined && task.source_version !== claimedVersion) {
    throw new RecommendationError(409, "task_changed");
  }
  // Task-owned metadata discovery includes locked materials, never client candidates.
  const ids = await deps.store.visibleIds(taskId, deps.userId);
  if (!ids.length) return ({ status: "empty", recommendations: [] });
  const embedding = await withEmbeddingDeadline(
    deps.getEmbedder(),
    buildTaskText(task),
    deps.embeddingTimeoutMs,
  );
  const matches = await deps.store.search(
    taskId,
    deps.userId,
    task,
    ids,
    embedding,
    querySignals(task),
    deps.config ?? DEFAULT_CONFIG,
    mode,
  );
  const details = matches.length
    ? await deps.store.visibleDetails(
      taskId,
      deps.userId,
      matches.map((m) => m.resource_id),
    )
    : [];
  // Recheck task and preview eligibility after ranking; full-content RLS stays separate.
  const current = await deps.store.loadTask(taskId, deps.userId, mode);
  if (!current) throw new RecommendationError(404, "task_not_found");
  if (mode === "automatic" && !current.is_stalled) {
    return ({ status: "not_stalled", recommendations: [] });
  }
  if (current.source_version !== task.source_version) {
    throw new RecommendationError(409, "task_changed");
  }
  const recommendations = matches.slice(0, 3).flatMap((m) => {
    const d = details.find((d) => d.id === m.resource_id);
    if (
      !d || d.title !== m.title ||
      (d.summary ?? "") !==
        Array.from(m.summary ?? "").slice(0, 500).join("") ||
      d.kind !== m.resource_type ||
      Date.parse(d.updated_at) !== Date.parse(m.resource_updated_at)
    ) return [];
    return [{
      resource_id: m.resource_id,
      title: m.title,
      summary: d.summary ?? "",
      mentor_id: d.mentor_id,
      mentor_name: d.mentor_name,
      has_access: d.has_access === true,
      type: m.resource_type,
    }];
  });
  return ({
    status: recommendations.length ? "ok" : "empty",
    task_version: task.source_version,
    sources: matches.filter((m) =>
      recommendations.some((r) => r.resource_id === m.resource_id)
    ),
    recommendations,
  });
}
