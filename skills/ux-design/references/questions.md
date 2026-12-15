# The interview

Ask before the first screen of a feature (not for a small change: state assumptions instead).
At most five questions per message, each with **your default** so the person can answer "defaults"
or correct one. Pick the questions whose answers would change the design; skip the rest. Record
the answers where the project keeps decisions (the item, a doc), so the next screen reuses them.

## The questions, and what each answer changes

| Ask | Default (for an internal business app) | Changes |
| --- | --- | --- |
| **Who uses it?** Roles, how expert, how many | Staff who use it daily and learn it once | Density, guidance, labels vs icons, onboarding |
| **What are the top 3 tasks**, in order of frequency? | Find a record, update it, see what needs attention | What is primary on each screen, navigation order, shortcuts |
| **How often, how long?** Many times a day, weekly, once? | Many short visits a day | Dense vs spacious, shortcuts, remembered filters, defaults |
| **On what device?** Desk, laptop, phone in the field, tablet | Desktop first; phone to look up and act on one record | Layout breakpoints, what the phone version leaves out |
| **How much data?** Rows per list, fields per record, growth | Hundreds to thousands of rows, 10-30 fields | Pagination vs infinite, search, filters, column choice, progressive disclosure |
| **What goes wrong?** Common mistakes, costly mistakes, irreversible ones | Mistyped data; deleting by accident | Validation, confirmations vs undo, defaults, audit trail |
| **What must be seen at a glance?** The status that drives action | Overdue, assigned to me, changed since last visit | Dashboard content, badges, sort order, highlighting |
| **Who else sees it?** Customers, managers, print, export | Internal only | Polish level, branding, print/export views |
| **Any look to match?** A brand, an app they like ("like Linear", "like GitHub") | The app's existing style; else neutral, GitHub-like | Tokens, density, tone; use their example as the reference to compare against |
| **Accessibility needs?** Known users with low vision, keyboard-only, screen readers | WCAG 2.2 AA as the floor | Contrast, sizes, keyboard paths |

## How to ask

```markdown
Before I lay out the Contacts screen, five quick ones (my assumption in brackets; "defaults" is fine):
1. Who works this list daily? [sales staff, a few dozen, all on desktop]
2. Their top task here? [find a contact and log a call]
3. How many contacts? [a few thousand, growing]
4. Phone use? [look up a contact and call them; no editing]
5. What must stand out? [contacts with an overdue follow-up]
```

- Ask about **their work**, never about design ("what colour?", "card or table?"). Design
  questions become options (SKILL.md, "Options, not open questions").
- When the answer is "I don't know", take the default and say it can change after they use it.
- Ask again only when a later screen depends on something new.

## Tasks into screens

From the answers, write before building:

1. **The primary task of this screen** in one sentence ("find a contact and log a call").
2. **The path**: the clicks or keys from landing to done; fewer for the frequent tasks.
3. **What is on screen**, in priority order: the primary content, the primary action, filters
   and secondary actions, metadata, and what is hidden behind a click (rare actions, history).
4. **The states** it can be in (empty, loading, error, partial, many, none permitted).
