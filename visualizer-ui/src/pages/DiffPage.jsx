import { useEffect, useState } from "react";
import { useParams } from "react-router-dom";
import { fetchDiff } from "../api/diff";
import DiffView from "../components/DiffView";
import "../styles/diff.css";

export default function DiffPage() {
  const { a, b } = useParams();
  const [diff, setDiff] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    let mounted = true;
    fetchDiff(a, b)
      .then((data) => {
        if (!mounted) return;
        if (data?.detail) {
          setError(String(data.detail));
          return;
        }
        setDiff(data);
      })
      .catch((err) => setError(String(err)));
    return () => {
      mounted = false;
    };
  }, [a, b]);

  if (error) {
    return (
      <main className="page">
        <p className="error">{error}</p>
      </main>
    );
  }
  if (!diff) {
    return (
      <main className="page">
        <p>Loading diff...</p>
      </main>
    );
  }

  return (
    <main className="page">
      <h1>
        Diff: {a} vs {b}
      </h1>
      <p className="sub">same: {String(diff.same)}</p>
      <DiffView diff={diff} />
    </main>
  );
}
