import { render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import GoldenCasesPage from "./GoldenCasesPage";

describe("GoldenCasesPage", () => {
  it("renders timeline and diff links from mock JSON", () => {
    render(
      <MemoryRouter>
        <GoldenCasesPage
          initialCases={[
            {
              skill: "diagnose",
              case: "auto_generated",
              trace_id: "trace-ui-21",
              input: { problem_description: "p" },
            },
          ]}
        />
      </MemoryRouter>,
    );

    const timelineLink = screen.getByRole("link", { name: "Timeline" });
    const diffLink = screen.getByRole("link", { name: "Diff" });

    expect(timelineLink.getAttribute("href")).toBe("/timeline/trace-ui-21");
    expect(diffLink.getAttribute("href")).toBe("/diff/trace-ui-21/trace-ui-21");
  });
});
