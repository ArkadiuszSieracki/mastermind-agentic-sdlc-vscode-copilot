export async function fetchGolden() {
  return fetch("/api/golden").then((r) => r.json());
}
