# Charts

Before a chart, decide whether a number with its change (a stat card) or a sorted table answers
the question better; often it does. Then read <https://railsui.com/charts> for the pattern of
the chart you need (types, states, metric cards), and the `dataviz` skill when installed.

## Two ways in this stack

**ruby_ui's `Chart`** (Chart.js; the gem has it): a `<canvas>` with the whole Chart.js config as
a Stimulus value. Cheap and enough for line, bar, area, doughnut.

```ruby
Chart(options: {
  type: "bar",
  data: { labels: months, datasets: [{ label: "Won deals", data: counts }] },
  options: { plugins: { legend: { display: false } }, scales: { y: { beginAtZero: true } } }
})
```

Needs its `chart` controller registered (`ruby-ui--chart`) and `chart.js` (pinned or vendored;
it imports `chart.js/auto`). The controller sets Chart.js's defaults from the theme's raw
variables on `<html>` (`--background`, `--foreground`, `--primary`, `--muted-foreground`,
`--border`, `--radius`), watches for the `.dark` class and destroys the chart on disconnect. An
app that maps ruby_ui's names onto its own variables (anfs-ui: `@theme inline`, no `--primary`
on `:root`) must define those raw names too, or pass colours in `options`. Series colours: the
theme's `--chart-1..5`, read in the browser, not hex in Ruby, so dark mode follows.

**Rails UI's `railsui_charts` gem** (MIT; <https://github.com/getrailsui/railsui_charts>,
ApexCharts, Rails only): helpers that take ActiveRecord group results
(`Deal.group_by_month(:closed_at).sum(:amount)` style hashes), with metric cards, small
multiples, empty and error states that keep the chart's height, and a filter form that is a GET
to a Turbo Frame (every view a URL). Its Pro tier (funnels, cohorts, sparkline tables, live
updates) is paid: do not copy it. Use the free gem in a Rails app with many charts; ruby_ui's
Chart for a few.

## Patterns worth taking (from railsui.com/charts)

- **Theme by CSS variables** resolved against the chart's own element (primary, muted, grid,
  text, surface, positive, negative, series 1-8, tooltip): a card can scope its own theme, and
  dark mode is the variables'. Keep geometry (bar radius, stroke width) in Ruby: a CSS variable
  reaches the JS as a string.
- **Create on `connect`, destroy on `disconnect`**: charts survive Turbo frames and streams.
- **States**: an empty panel and an error panel the same height as the chart (no layout jump); a
  skeleton for a metric card; on refetch, fade the old render under `aria-busy` rather than
  flashing a skeleton.
- **Metric card**: the value, its delta against the previous period, the period named, a
  sparkline, and `positive_is_good: false` for metrics where down is good (churn, response
  time).
- **Palette**: a categorical order checked for colour-blind separation and 3:1 contrast in light
  and dark; pies capped at about four slices plus "Other"; a legend whenever there are two or
  more series, so colour is never the only cue.
- **Accessibility**: a visually hidden data table beside each chart.
- **Comparison**: an area chart with the previous period overlaid (`compare:`) instead of two
  charts.
- No toolbar, transparent background, redraw on resize.

## Chart rules (with ux-design's status language)

- Time on the x axis is a line (or bars for counts per period); categories are bars, sorted;
  part-of-whole is a stacked bar before a pie.
- Status colours (success, warning, danger) mean status only; series use the categorical
  palette.
- Label directly where possible; axis from zero for bars; units in the title or axis.
- Every chart links to the rows behind it.
