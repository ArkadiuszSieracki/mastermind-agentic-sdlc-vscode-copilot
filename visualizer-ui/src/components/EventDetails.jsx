export default function EventDetails({ event }) {
  if (!event) {
    return <div className="empty">Select an event to inspect details.</div>;
  }

  return (
    <div className="event-details">
      <h3>{event.stage}</h3>
      <p className="timestamp">Timestamp: {event.timestamp}</p>
      <pre>
        <code>{JSON.stringify(event.data, null, 2)}</code>
      </pre>
    </div>
  );
}
