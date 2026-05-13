import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { fetchGolden } from "../api/golden";
import "../styles/timeline.css";

export default function GoldenCasesPage({ initialCases = null }) {
  const [rows, setRows] = useState(initialCases ?? []);
  const [error, setError] = useState("");

  useEffect(() => {
    if (initialCases) {
      return;
    }

    let mounted = true;
    fetchGolden()
      .then((data) => {
        if (!mounted) return;
        if (data?.detail) {
          setError(String(data.detail));
          return;
        }
        setRows(Array.isArray(data) ? data : []);
      })
      .catch((err) => setError(String(err)));

    return () => {
      mounted = false;
    };
  }, [initialCases]);

  if (error) {
    return (
      <main className="page">
        <p className="error">{error}</p>
      </main>
    );
  }

  return (
    <main className="page">
      <h1>Golden Regression Cases</h1>
      <table className="golden-table">
        <thead>
          <tr>
            <th>Skill</th>
            <th>Case</th>
            <th>Trace</th>
            <th>Timeline</th>
            <th>Diff</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => {
            const traceId = String(row.trace_id || "");
            return (
              <tr key={`${row.skill}-${row.case}`}>
                <td>{row.skill}</td>
                <td>{row.case}</td>
                <td>{traceId || "(missing)"}</td>
                <td>
                  {traceId ? (
                    <Link to={`/timeline/${traceId}`}>Timeline</Link>
                  ) : (
                    <span>-</span>
                  )}
                </td>
                <td>
                  {traceId ? (
                    <Link to={`/diff/${traceId}/${traceId}`}>Diff</Link>
                  ) : (
                    <span>-</span>
                  )}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </main>
  );
}
