export default function RetryChart({ timeline }) {
  const events = timeline?.events ?? [];
  const points = events
    .filter((e) => e.stage === "snapshot_sampling")
    .map((e, idx) => ({
      name: `sample-${idx + 1}`,
      value: Number(e.data?.sampling_attempt ?? 0),
    }));

  return (
    <section className="panel">
      <h3>Retry Per Stage</h3>
      {points.length === 0 ? (
        <p>No sampling retries in this trace.</p>
      ) : (
        <div className="bars">
          {points.map((p) => (
            <div key={p.name} className="bar-row">
              <span>{p.name}</span>
              <div
                className="bar"
                style={{ width: `${Math.max(6, p.value * 24)}px` }}
              />
              <strong>{p.value}</strong>
            </div>
          ))}
        </div>
      )}
    </section>
  );
}
