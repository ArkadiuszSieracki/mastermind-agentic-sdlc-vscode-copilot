import { Navigate, Route, Routes } from "react-router-dom";
import TimelinePage from "./pages/TimelinePage";
import DiffPage from "./pages/DiffPage";
import GoldenCasesPage from "./pages/GoldenCasesPage";

export default function App() {
  return (
    <Routes>
      <Route
        path="/"
        element={
          <Navigate
            to="/timeline/regression-diagnose-auto_generated-dc7a08e4-0f68-414a-9187-f657086d6096"
            replace
          />
        }
      />
      <Route path="/golden" element={<GoldenCasesPage />} />
      <Route path="/timeline/:trace_id" element={<TimelinePage />} />
      <Route path="/diff/:a/:b" element={<DiffPage />} />
    </Routes>
  );
}
