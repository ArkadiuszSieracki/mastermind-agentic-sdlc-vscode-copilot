import { useEffect, useMemo, useState } from "react";
import EventDetails from "./EventDetails";

export default function TimelineView({
  timeline,
  selectedIndex = null,
  onSelectIndex = null,
}) {
  const [internalIndex, setInternalIndex] = useState(0);
  const events = timeline?.events ?? [];
  const activeIndex = selectedIndex ?? internalIndex;

  useEffect(() => {
    if (events.length === 0) return;
    const bounded = Math.max(0, Math.min(activeIndex, events.length - 1));
    if (selectedIndex == null && bounded !== internalIndex) {
      setInternalIndex(bounded);
    }
  }, [activeIndex, events.length, internalIndex, selectedIndex]);

  useEffect(() => {
    const node = document.getElementById(`timeline-event-${activeIndex}`);
    if (node && typeof node.scrollIntoView === "function") {
      node.scrollIntoView({ behavior: "smooth", block: "nearest" });
    }
  }, [activeIndex]);

  function selectIndex(idx) {
    if (onSelectIndex) {
      onSelectIndex(idx);
      return;
    }
    setInternalIndex(idx);
  }

  const grouped = useMemo(() => {
    const map = new Map();
    for (const event of events) {
      const key = event.stage;
      if (!map.has(key)) {
        map.set(key, []);
      }
      map.get(key).push(event);
    }
    return Array.from(map.entries());
  }, [events]);

  return (
    <div className="timeline-layout">
      <aside className="timeline-left" data-testid="event-list">
        {grouped.map(([stage, stageEvents]) => (
          <details key={stage} open>
            <summary>{stage}</summary>
            {stageEvents.map((event) => {
              const idx = events.indexOf(event);
              return (
                <button
                  id={`timeline-event-${idx}`}
                  key={`${stage}-${idx}`}
                  className={
                    idx === activeIndex ? "event-btn active" : "event-btn"
                  }
                  onClick={() => selectIndex(idx)}
                >
                  <span>{event.stage}</span>
                  <small>{event.timestamp}</small>
                </button>
              );
            })}
          </details>
        ))}
      </aside>
      <main className="timeline-right">
        <EventDetails event={events[activeIndex]} />
      </main>
    </div>
  );
}
