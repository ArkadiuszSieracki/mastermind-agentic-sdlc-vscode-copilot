import { useEffect, useMemo, useState } from "react";
import { fetchBehavior } from "../api/behavior";

const STAGES = [
  "input",
  "rag",
  "prompt",
  "sampling",
  "parse",
  "validation",
  "observe",
  "output",
];
const EVENT_TYPES = [
  "sampling_error",
  "parse_error",
  "validation_error",
  "override_applied",
  "success",
];

function cellEvents(events, stage, eventType) {
  return events.filter((e) => e.stage === stage && e.event_type === eventType);
}

export default function Heatmap({
  traceId,
  events: initialEvents = null,
  onSelectEvent,
}) {
  const [events, setEvents] = useState(initialEvents ?? []);

  useEffect(() => {
    if (initialEvents || !traceId) {
      return;
    }

    let mounted = true;
    fetchBehavior(traceId)
      .then((data) => {
        if (!mounted) return;
        const apiEvents = Array.isArray(data?.events) ? data.events : [];
        setEvents(apiEvents);
      })
      .catch(() => {
        if (!mounted) return;
        setEvents([]);
      });

    return () => {
      mounted = false;
    };
  }, [traceId, initialEvents]);

  const maxValue = useMemo(() => {
    let max = 1;
    for (const stage of STAGES) {
      for (const eventType of EVENT_TYPES) {
        const value = cellEvents(events, stage, eventType).length;
        if (value > max) max = value;
      }
    }
    return max;
  }, [events]);

  return (
    <section className="panel">
      <h3>Behaviorist.observe Heatmap</h3>
      <div className="heatmap-matrix-wrap">
        <table className="heatmap-matrix">
          <thead>
            <tr>
              <th>event_type \ stage</th>
              {STAGES.map((stage) => (
                <th key={stage}>{stage}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {EVENT_TYPES.map((eventType) => (
              <tr key={eventType}>
                <th>{eventType}</th>
                {STAGES.map((stage) => {
                  const entries = cellEvents(events, stage, eventType);
                  const value = entries.length;
                  const opacity = Math.min(1, value / maxValue);
                  const title = `${eventType} @ ${stage}: ${value}`;

                  return (
                    <td key={`${eventType}-${stage}`}>
                      <button
                        type="button"
                        className="heatmap-cell"
                        data-testid={`heatmap-cell-${eventType}-${stage}`}
                        title={title}
                        style={{
                          backgroundColor: `rgba(15, 118, 110, ${0.1 + opacity * 0.8})`,
                        }}
                        onClick={() => {
                          if (!onSelectEvent || value === 0) return;
                          onSelectEvent({
                            stage,
                            event_type: eventType,
                            entries,
                          });
                        }}
                      >
                        {value}
                      </button>
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
