export async function fetchTimeline(traceId) {
  return fetch(`/api/timeline/${traceId}`).then((r) => r.json());
}

export async function fetchCases() {
  return fetch(`/api/cases`).then((r) => r.json());
}
