export async function fetchBehavior(traceId) {
  return fetch(`/api/behavior/${traceId}`).then((r) => r.json());
}
