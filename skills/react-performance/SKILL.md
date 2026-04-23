---
name: react-performance
description: "React performance optimization - memoization, list virtualization, lazy loading, bundle size. Use for: slow render, list with thousands of elements, excessive re-renders, useMemo, useCallback, React.memo, lazy, Suspense."
argument-hint: "Describe performance issue or provide component for analysis - the agent will indicate what and how to optimize."
---

# React Performance - optimization patterns

## When to use

- Component renders too often (excessive re-renders)
- List with hundreds/thousands of elements is slow
- Heavy computation runs on every render
- Bundle/chunk is too large (long initial load)
- Handler is recreated on every render

## Primary rule

**Do not optimize prematurely.** Measure first (React DevTools Profiler), then optimize. Premature memoization hurts readability and can be slower than no optimization.

## useMemo - expensive calculations

```tsx
// [BAD] Calculation on every render
function RecordingStats({ recordings }) {
  const stats = computeHeavyStats(recordings); // expensive
  return <StatsChart data={stats} />;
}

// [OK] Memoize only when computeHeavyStats is actually expensive
const stats = useMemo(
  () => computeHeavyStats(recordings),
  [recordings], // recalculate only when recordings changes
);
```

**When NOT to use useMemo:**

- Simple calculations (filter on array of 10 elements)
- Creating objects/arrays as effect dependencies -> use `useRef` or move outside component instead

## useCallback - stable handlers

```tsx
// [BAD] Handler recreated on every render
// Problem when passed to a memoized child component
const handleDelete = (id: string) => deleteRecording(id);

// [OK] Stable reference
const handleDelete = useCallback(
  (id: string) => deleteRecording(id),
  [deleteRecording], // from React Query mutation - usually stable
);
```

## React.memo - preventing child re-renders

```tsx
// [OK] When component receives same props but parent changes
const RecordingCard = React.memo(function RecordingCard({
  recording,
  onDelete,
}) {
  return (
    <StyledCard>
      <Typography>{recording.name}</Typography>
      <IconButton onClick={() => onDelete(recording.id)} />
    </StyledCard>
  );
});
// Note: requires stable props (useCallback for handlers, useMemo for objects)
```

## List virtualization - mandatory for 100+ elements

```tsx
// [BAD] Renders all 5000 elements to DOM
{
  recordings.map((r) => <RecordingCard key={r.id} recording={r} />);
}

// [OK] Renders only visible elements (react-window or @tanstack/react-virtual)
import { FixedSizeList } from "react-window";

<FixedSizeList
  height={600}
  itemCount={recordings.length}
  itemSize={72}
  width="100%"
>
  {({ index, style }) => (
    <div style={style}>
      <RecordingCard recording={recordings[index]} onDelete={handleDelete} />
    </div>
  )}
</FixedSizeList>;
```

## Lazy loading - code splitting

```tsx
// [BAD] All pages in one bundle
import { TrainingPage } from "@/training/components/TrainingPage";

// [OK] Lazy load for pages and heavy components
const TrainingPage = lazy(() => import("@/training/components/TrainingPage"));

// In router with Suspense:
<Suspense fallback={<PageSkeleton />}>
  <TrainingPage />
</Suspense>;
```

## Stable list keys

```tsx
// [BAD] Index as key - causes unnecessary re-mounts when sorting/filtering
{recordings.map((r, i) => <RecordingCard key={i} ... />)}

// [OK] Stable unique identifier
{recordings.map(r => <RecordingCard key={r.id} ... />)}
```

## React Query - query optimization

```tsx
// Queries that rarely change - long staleTime
useQuery({
  queryKey: ["workflow-models"],
  queryFn: fetchWorkflowModels,
  staleTime: 5 * 60 * 1000, // 5 minutes
  gcTime: 10 * 60 * 1000, // 10 minutes in cache
});

// Prefetch next page
const prefetchNextPage = () =>
  queryClient.prefetchQuery({
    queryKey: ["recordings", page + 1],
    queryFn: () => fetchRecordings(page + 1),
  });
```

## Problem detection

1. **React DevTools Profiler** -> Flame chart -> gray bars are unnecessary re-renders
2. **why-did-you-render** -> library that marks redundant re-renders in console
3. **Network tab** -> check chunk sizes (> 500KB = lazy-load candidate)
4. **Lighthouse** -> TBT and TTI identify long JS tasks

## Checklist

- [ ] Lists > 100 elements use virtualization (`react-window` / `@tanstack/react-virtual`)
- [ ] Heavy calculations use `useMemo` with correct dependencies
- [ ] Handlers passed to memoized children use `useCallback`
- [ ] Pages and heavy modules are loaded through `lazy()` + `Suspense`
- [ ] List keys are stable IDs, not indexes
- [ ] `staleTime` set for queries that rarely change data
