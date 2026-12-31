# WinEraser AR (مِمْحاة ويندوز) — Design System Memory

> Structured following `Dammyjay93/interface-design`, `nextlevelbuilder/ui-ux-pro-max-skill`, `google-gemini/demolab`, `meta/astryx`, `guanmo-ai/ui-moments`, and `arjun988/blender-skills`.

## 1. Visual Direction & Color World
- **Mode:** Obsidian Precision Dark Mode (crafted for system administrators & power users removing apps safely).
- **Primary Background (`--bg-canvas`):** `#090B10` (deep cool obsidian, never flat `#000`)
- **Surface 1 (`--bg-surface`):** `#11151E` (main shell, sidebar, cards)
- **Surface 2 (`--bg-elevated`):** `#171C28` (hovered rows, modal dialogs, toolbars)
- **Surface 3 (`--bg-glass`):** `rgba(23, 28, 40, 0.72)` with `backdrop-filter: blur(18px)`
- **Border Hairline (`--border-subtle`):** `rgba(255, 255, 255, 0.07)`
- **Border Active (`--border-strong`):** `rgba(99, 102, 241, 0.45)`
- **Accent Primary (`--accent`):** `#6366F1` (Electric Indigo — calm precision)
- **Accent Glow (`--accent-soft`):** `rgba(99, 102, 241, 0.16)`
- **Danger (`--danger`):** `#F43F5E` (Crimson Rose — destructive uninstall actions)
- **Warning (`--warning`):** `#F59E0B` (Amber — protected Windows system apps)
- **Success (`--success`):** `#10B981` (Emerald — verified safe removal / restore point)
- **Text Hierarchy:**
  - Primary: `#F1F5F9`
  - Secondary: `#94A3B8`
  - Muted: `#64748B`

## 2. Typography & RTL Rhythm
- **Direction:** `dir="rtl"`, `lang="ar"`
- **Font Stack:** `'Tajawal', 'Cairo', 'Segoe UI', system-ui, sans-serif` (with clean local fallback so it looks crisp even offline on Windows).
- **Tabular Numerals:** `font-variant-numeric: tabular-nums` for app sizes, counts, and timestamps.
- **Scale:** Tight information-dense hierarchy (`11px` badges, `12.5px` metadata, `14px` body/list items, `16px` section heads, `22px` KPIs, `28px` hero title).

## 3. Component Craft (`meta/astryx` inspired)
- Strictly accessible focus rings (`:focus-visible`), ARIA roles, keyboard shortcuts (`Ctrl+K` or `/` for search, `Esc` to close dialogs).
- Consistent radii: `--r-sm: 8px`, `--r-md: 12px`, `--r-lg: 16px`, `--r-xl: 20px`.
- Consistent height tokens for controls: `36px` inputs/buttons, `44px` sidebar nav items.

## 4. Micro-Interactions (`guanmo-ai/ui-moments` inspired)
- Spring easing (`cubic-bezier(0.22, 1, 0.36, 1)`) on drawers, modals, and list entry.
- Tactile button press (`scale(0.97)` on active).
- Animated radial ring / progress indicator for batch uninstalls.
- Smooth sliding pill indicator on active filter tabs.
- Subtle 3D specular icon badge inspired by `arjun988/blender-skills` glass/metallic studio lighting.
