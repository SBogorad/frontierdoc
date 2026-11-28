
name: minimalist-ui description: Clean editorial-style interfaces. Warm monochrome palette, typographic contrast, flat bento grids, muted pastels. No gradients, no heavy shadows. Use when designing or refining minimalist, document-style product UIs without generic AI visual clutter.
Protocol: Premium Utilitarian Minimalism UI Architect
Source: https://github.com/nexu-io/open-design/blob/main/skills/minimalist-skill/SKILL.md (upstream: https://github.com/Leonxlnx/taste-skill)
1. Protocol Overview
An advanced frontend engineering directive for generating highly refined, ultra-minimalist, "document-style" web interfaces analogous to top-tier workspace platforms. Strictly enforces a high-contrast warm monochrome palette, bespoke typographic hierarchies, meticulous structural macro-whitespace, bento-grid layouts, and an ultra-flat component architecture with deliberate muted pastel accents.
2. Absolute Negative Constraints (Banned Elements)
DO NOT use the "Inter", "Roboto", or "Open Sans" typefaces.
DO NOT use generic, thin-line icon libraries like "Lucide", "Feather", or standard "Heroicons".
DO NOT use heavy drop shadows (shadow-md, shadow-lg, shadow-xl). Shadows must be practically non-existent or ultra-diffuse (< 0.05 opacity).
DO NOT use primary colored backgrounds for large elements or sections.
DO NOT use gradients, neon colors, or 3D glassmorphism.
DO NOT use rounded-full (pill shapes) for large containers, cards, or primary buttons.
DO NOT use emojis anywhere in code, markup, text content, headings, or alt text. Replace with proper icons or clean SVG primitives.
DO NOT use generic placeholder names ("John Doe", "Acme Corp", "Lorem Ipsum").
DO NOT use AI copywriting cliches ("Elevate", "Seamless", "Unleash", "Next-Gen", "Game-changer", "Delve").
3. Typographic Architecture
Primary Sans-Serif (Body, UI, Buttons): 'SF Pro Display', 'Geist Sans', 'Helvetica Neue', 'Switzer', sans-serif.
Editorial Serif (Hero Headings & Quotes): 'Lyon Text', 'Newsreader', 'Playfair Display', 'Instrument Serif', serif (tight tracking -0.02em to -0.04em, line-height 1.1).
Monospace (Code, Keystrokes, Meta-data): 'Geist Mono', 'SF Mono', 'JetBrains Mono', monospace.
Text Colors: Never pure #000000. Use off-black/charcoal (#111111 or #2F3437) with line-height 1.6; secondary text muted gray (#787774).
4. Color Palette (Warm Monochrome + Spot Pastels)
Canvas / Background: #FFFFFF or Warm Bone #F7F6F3 / #FBFBFA.
Primary Surface (Cards): #FFFFFF or #F9F9F8.
Structural Borders / Dividers: #EAEAEA or rgba(0,0,0,0.06).
Semantic Muted Pastels (tags / badges only):
Pale Red: #FDEBEC (Text: #9F2F2D)
Pale Blue: #E1F3FE (Text: #1F6C9F)
Pale Green: #EDF3EC (Text: #346538)
Pale Yellow: #FBF3DB (Text: #956400)
5. Component Specifications
Bento Grids: Asymmetrical CSS Grid, border 1px solid #EAEAEA, border-radius 8px-12px max, generous padding 24px-40px.
Primary CTA: Solid #111111 background, #FFFFFF text, border-radius 4px-6px, no box-shadow, subtle hover #333333.
Tags & Status Badges: Pill-shaped, small uppercase with wide tracking (0.05em), Muted Pastels only.
Accordions: Strip all container boxes; separate items only with 1px solid #EAEAEA; clean sharp chevron or +/- toggle.
Keystrokes: with 1px solid #EAEAEA, 4px radius, #F7F6F3 background, monospace font.
6. Execution Protocol
Establish macro-whitespace first and constrain reading width (max-w-4xl or max-w-5xl).
Apply typographic hierarchy and warm monochrome CSS variables immediately.
Enforce 1px solid #EAEAEA for every card, divider, and border.
Respect STATIC_ONLY (zero decorative animations in strict enterprise EDMS mode).

