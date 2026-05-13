import { render, screen } from "@testing-library/react";
import Heatmap from "./Heatmap";

describe("Heatmap", () => {
  it("renders heatmap cells from mock JSON", () => {
    render(
      <Heatmap
        events={[
          {
            stage: "sampling",
            event_type: "sampling_error",
            timestamp: "1",
            overrides: {},
          },
          {
            stage: "output",
            event_type: "success",
            timestamp: "2",
            overrides: {},
          },
        ]}
      />,
    );

    expect(
      screen.getByTestId("heatmap-cell-sampling_error-sampling"),
    ).toBeInTheDocument();
    expect(
      screen.getByTestId("heatmap-cell-success-output"),
    ).toBeInTheDocument();
  });
});
