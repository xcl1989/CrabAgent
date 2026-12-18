/** Legacy keys can carry a more specific kind than the storage bucket. */
export function memoryGroup({ key, memory_type }: { key: string; memory_type?: string }) {
  if (/^(user_preference|user_pref):/.test(key)) return "user_preference";
  if (/^(architecture|api|dependency|project|convention|tech_stack|decision):/.test(key)) return "project";
  if (key.startsWith("lesson:") || memory_type === "lesson" || memory_type === "agent_lesson") return "agent_lesson";
  return memory_type === "user_preference" || memory_type === "user_profile" ? "user_preference" : "project";
}
