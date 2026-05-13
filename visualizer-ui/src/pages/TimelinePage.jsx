import { useEffect, useState } from "react";
import { useParams } from "react-router-dom";
import { fetchTimeline } from "../api/timeline";
import TimelineView from "../components/TimelineView";
import Heatmap from "../components/Heatmap";
import RetryChart from "../components/RetryChart";
import ChunkingChart from "../components/ChunkingChart";
import "../styles/timeline.css";

export default function TimelinePage() {
  const { trace_id } = useParams();
  const [timeline, setTimeline] = useState(null);
  const [error, setError] = useState("");
  const [selectedIndex, setSelectedIndex] = useState(0);

  useEffect(() => {
    let mounted = true;
    fetchTimeline(trace_id)
      .then((data) => {
        if (!mounted) return;
        if (data?.detail) {
          setError(String(data.detail));
          return;
        }
        setTimeline(data);
      })
      .catch((err) => setError(String(err)));
    return () => {
      mounted = false;
    };
  }, [trace_id]);

  if (error) {
    return (
      <main className="page">
        <p className="error">{error}</p>
      </main>
    );
  }
  if (!timeline) {
    return (
      <main className="page">
        <p>Loading timeline...</p>
      </main>
    );
  }

  function handleHeatmapSelect(target) {
    if (!target) return;
    const idx = timeline.events.findIndex((e) => {
      const eventType = e?.data?.event_type;
      return eventType === target.event_type;
    });
    if (idx >= 0) {
      setSelectedIndex(idx);
    }
  }

  return (
    <main className="page">
      <h1>Timeline: {timeline.trace_id}</h1>
      <p className="sub">Skill: {timeline.skill_name}</p>
      <div className="dashboard">
        <Heatmap traceId={trace_id} onSelectEvent={handleHeatmapSelect} />
        <RetryChart timeline={timeline} />
        <ChunkingChart timeline={timeline} />
      </div>
      <TimelineView
        timeline={timeline}
        selectedIndex={selectedIndex}
        onSelectIndex={setSelectedIndex}
      />
    </main>
  );
}
