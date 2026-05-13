export async function fetchDiff(a, b) {
  return fetch(`/api/diff/${a}/${b}`).then((r) => r.json());
}
