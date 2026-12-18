# ChatGPTR interface

## Scope
An everyday Russian-language AI workspace. Keep existing product functions, personal accounts, chat and project data, providers, subscriptions and the original purple orb identity. Do not copy another assistant's interface.

## Visual system
- Dark graphite-violet surfaces and a light neutral variant. A single lilac accent indicates primary actions or selection.
- 268px desktop sidebar; tools stay in a disclosure, history and search remain visible, profile and settings stay at the bottom. On phones the sidebar becomes a drawer.
- A 760px reading and composer measure. The opening screen aligns its text, actions and composer, with the original orb beside the heading. Suggestions use compact rows rather than oversized cards.
- System type; 13–15px controls, 16px prompts, adjustable conversation text. Visible keyboard focus, readable placeholder and secondary text, and labels on icon buttons.
- 120–180ms control feedback. Popovers open from their triggers; the mobile drawer moves with a transform rather than a layout animation. No decorative full-page loading sequence or repeated message entrances. Existing voice activity remains functional.
- The orb retains a gentle transform-only idle animation. Reduced-motion preferences are respected.

## Validation
`index.html` retains all previous element IDs, main application script and feature handlers. `interface.css` is the new visual layer. The Playwright smoke test uses synthetic API responses, not personal account credentials or the live backend; it covers the major interface interactions and phone/desktop layout. Run it before publishing.
