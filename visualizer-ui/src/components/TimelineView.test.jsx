import { render, screen, within } from "@testing-library/react";
import TimelineView from "./TimelineView";

const timeline = {
  trace_id: "trace-test-19",
  skill_name: "diagnose",
  events: [
    {
      stage: "snapshot_input",
      timestamp: "1",
      data: { a: 1 },
    },
    {
      stage: "snapshot_output",
      timestamp: "2",
      data: { b: 2 },
    },
  ],
};

describe("TimelineView", () => {
  it("renders event list from JSON", () => {
    render(<TimelineView timeline={timeline} />);
    const eventList = screen.getByTestId("event-list");
    expect(eventList).toBeInTheDocument();
    expect(
      within(eventList).getAllByText("snapshot_input").length,
    ).toBeGreaterThan(0);
    expect(
      within(eventList).getAllByText("snapshot_output").length,
    ).toBeGreaterThan(0);
  });
});
