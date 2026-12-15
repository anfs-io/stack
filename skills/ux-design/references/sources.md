# Sources

What this skill draws on, and when to go and read each. Read the source when a rule here is not
enough to decide, or when the person asks why.

## Principles and guidelines

| Source | Read it for |
| --- | --- |
| [Refactoring UI](https://www.refactoringui.com/) (book, paid; Adam Wathan, Steve Schoger) | Hierarchy, spacing and sizing systems, colour palettes, depth: the developer's design book this skill's hierarchy and token rules follow |
| [Nielsen's 10 usability heuristics](https://www.nngroup.com/articles/ten-usability-heuristics/), [how to run a heuristic evaluation](https://www.nngroup.com/articles/how-to-conduct-a-heuristic-evaluation/) | Reviewing a flow, not just a screen: status visibility, error recovery, consistency |
| [NN/g: data tables](https://www.nngroup.com/articles/data-tables/), [empty states](https://www.nngroup.com/articles/empty-state-interface-design/) | Table and empty-state design in depth |
| [Laws of UX](https://lawsofux.com/) | Named effects to justify a choice (Hick, Fitts, Doherty threshold, proximity) |
| [WCAG 2.2 quick reference](https://www.w3.org/WAI/WCAG22/quickref/), [WebAIM contrast checker](https://webaim.org/resources/contrastchecker/) | The accessibility floor (AA): contrast, target size, focus |
| [WAI-ARIA Authoring Practices: patterns](https://www.w3.org/WAI/ARIA/apg/patterns/) | Keyboard and ARIA for a dialog, menu, combobox, tabs, grid before building one |
| [Vercel web interface guidelines](https://vercel.com/design/guidelines) | Interaction details (forms, focus, loading, animation, touch); also the `web-design-guidelines` skill |
| [GOV.UK Design System](https://design-system.service.gov.uk/) | Forms, error messages, question pages, plain language: the best-researched form patterns there are |
| [GitHub Primer](https://primer.style/), [Atlassian](https://atlassian.design/), [Shopify Polaris](https://polaris-react.shopify.com/), [IBM Carbon](https://carbondesignsystem.com/) | Dense work tools: tables, filters, status labels, empty states, admin layouts. Primer for a GitHub-like look |
| [shadcn/ui theming](https://ui.shadcn.com/docs/theming), [Radix colours: the scale](https://www.radix-ui.com/colors/docs/palette-composition/understanding-the-scale) | Semantic colour tokens (ruby_ui uses shadcn's names), what each step of a colour scale is for |
| [Material 3](https://m3.material.io/), [Apple HIG](https://developer.apple.com/design/human-interface-guidelines) | Platform conventions for mobile and touch |

## Agent skills read (2026-12-16) and what was taken

| Skill | Licence | Taken |
| --- | --- | --- |
| [anthropics/skills: frontend-design](https://github.com/anthropics/skills/tree/main/skills/frontend-design) | Apache-2.0 | The words section, the generated-UI tells, plan-then-critique with screenshots. Its aim (a distinctive marketing page) is not ours |
| [vercel-labs/agent-skills: web-design-guidelines](https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines) | MIT | Adopted as is (a code-level review, `file:line` findings); the checklist points to it |
| [dammyjay93/interface-design](https://github.com/dammyjay93/interface-design) | MIT | Intent questions for tools and dashboards (who, the verb), density as a decision, recording decisions for the next screen |
| [pbakaus/impeccable](https://github.com/pbakaus/impeccable) | Apache-2.0 | Product-UI stance (skeletons over spinners, modal is rarely the first answer), P0-P3 severities |
| [pproenca/dot-skills: design-review](https://github.com/pproenca/dot-skills) | MIT | The critique table (Where, Now, Change to, Why) and top-3 fixes |
| [anthropics/knowledge-work-plugins: design-critique, ux-copy, accessibility-review](https://github.com/anthropics/knowledge-work-plugins) | Apache-2.0 | Critique order (first impression first), error and empty-state copy, the A/B/C alternatives form |
| [julianoczkowski/designer-skills: design-brief](https://github.com/julianoczkowski/designer-skills) | Apache-2.0 | Asking with a recommended answer per question |
