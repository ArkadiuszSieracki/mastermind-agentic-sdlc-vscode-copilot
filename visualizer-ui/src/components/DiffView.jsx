export default function DiffView({ diff }) {
  const items = diff?.differences ?? [];

  if (!items.length) {
    return <div className="diff-empty">No differences detected.</div>;
  }

  return (
    <div className="diff-list">
      {items.map((item, idx) => (
        <div className="diff-card" key={`${item.field}-${idx}`}>
          <h4>
            {item.stage} :: {item.field}
          </h4>
          <div className="diff-grid">
            <pre>
              <code>{JSON.stringify(item.a, null, 2)}</code>
            </pre>
            <pre>
              <code>{JSON.stringify(item.b, null, 2)}</code>
            </pre>
          </div>
        </div>
      ))}
    </div>
  );
}
