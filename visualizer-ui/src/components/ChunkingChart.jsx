export default function ChunkingChart({ timeline }) {
  const inputEvent = (timeline?.events ?? []).find(
    (e) => e.stage === "snapshot_input",
  );
  const chunks = inputEvent?.data?.rag_context?.chunks ?? {};
  const labels = Object.keys(chunks);

  return (
    <section className="panel">
      <h3>Chunking + RAG Hits</h3>
      {labels.length === 0 ? (
        <p>No chunk metadata in this timeline.</p>
      ) : (
        <div className="bars">
          {labels.map((label) => {
            const value = Array.isArray(chunks[label])
              ? chunks[label].length
              : 0;
            return (
              <div key={label} className="bar-row">
                <span>{label}</span>
                <div
                  className="bar alt"
                  style={{ width: `${Math.max(6, value * 18)}px` }}
                />
                <strong>{value}</strong>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}
