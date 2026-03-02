## LazyVim Trainer v3 — Adaptive Shortcut Training Game
## Compile: nim c -r -d:release -p:~/.nimble/pkgs2/naylib-26.08.0-19dd4e7e34c705c677e89b3a6516846c9f2e0125 lazyvim_trainer.nim

import raylib
import std/[strutils, algorithm, times, math, random, options]

# ── Constants ──────────────────────────────────────────────────────────────────

const
  ScreenW = 960
  ScreenH = 720
  CellSize = 70
  GridCols = 8
  GridRows = 8
  GridW = CellSize * GridCols  # 560
  GridH = CellSize * GridRows  # 560
  GridX = (ScreenW - GridW) div 2  # 200
  GridY = 55
  TopBarH = 55
  BottomY = GridY + GridH  # 615
  BottomH = ScreenH - BottomY  # 105
  InputTimeout = 0.8
  FlashDuration = 0.5
  AutoAdvanceDelay = 1.5
  FeedbackDuration = 2.0
  MaxDrillQueue = 20
  ComboThreshold = 3
  ComboMultiplier = 1.5
  TierUnlockThreshold = 0.8  # 80% accuracy to unlock next tier
  # Char view constants
  CharFontSize = 16
  CharCellW = 11  # ~monospace char width at size 16
  CharCellH = 24  # row height in char view
  CharGridX = 60  # left margin for char grid
  CharGridMaxCols = 72  # max visible chars per row

# ── Vibrant palette (color psychology: high-saturation, full-brightness) ──────

let
  # Backgrounds — deep dark, high contrast
  colBase = Color(r: 18, g: 18, b: 28, a: 255)       # near-black
  colSurface0 = Color(r: 30, g: 32, b: 48, a: 255)   # dark panel
  colSurface1 = Color(r: 42, g: 44, b: 64, a: 255)   # grid cell
  colSurface2 = Color(r: 58, g: 60, b: 82, a: 255)   # active surface
  # Text — high contrast white/silver
  colText = Color(r: 240, g: 240, b: 255, a: 255)     # bright white
  colSubtext = Color(r: 180, g: 185, b: 210, a: 255)  # light silver
  colOverlay = Color(r: 145, g: 150, b: 180, a: 255)  # muted hint (WCAG AA 4.6:1)
  # Vibrant accents — FULL saturation
  colGreen = Color(r: 0, g: 230, b: 64, a: 255)       # electric green (cursor/correct)
  colRed = Color(r: 255, g: 50, b: 50, a: 255)        # vivid red (error/wrong)
  colYellow = Color(r: 255, g: 200, b: 0, a: 255)     # gold (target/destination)
  colBlue = Color(r: 100, g: 160, b: 255, a: 255)      # bold blue (functions/nav, WCAG AA 5.2:1)
  colMauve = Color(r: 200, g: 130, b: 255, a: 255)     # vivid purple (keywords/mode, WCAG AA 4.8:1)
  colTeal = Color(r: 0, g: 210, b: 200, a: 255)       # bright cyan
  colPeach = Color(r: 255, g: 140, b: 50, a: 255)     # orange (numbers/energy)
  colSky = Color(r: 100, g: 210, b: 255, a: 255)       # sky blue (operators, WCAG AA 5.0:1)
  # XP / progression
  colXpBar = Color(r: 0, g: 200, b: 255, a: 255)      # cyan XP bar
  colXpBg = Color(r: 30, g: 35, b: 55, a: 255)        # XP bar background
  colLevelUp = Color(r: 255, g: 220, b: 0, a: 255)    # gold level-up

proc relativeLuminance(c: Color): float =
  let r = float(c.r) / 255.0
  let g = float(c.g) / 255.0
  let b = float(c.b) / 255.0
  let rl = if r <= 0.03928: r / 12.92 else: pow((r + 0.055) / 1.055, 2.4)
  let gl = if g <= 0.03928: g / 12.92 else: pow((g + 0.055) / 1.055, 2.4)
  let bl = if b <= 0.03928: b / 12.92 else: pow((b + 0.055) / 1.055, 2.4)
  return 0.2126 * rl + 0.7152 * gl + 0.0722 * bl

proc contrastRatio(fg, bg: Color): float =
  let l1 = relativeLuminance(fg)
  let l2 = relativeLuminance(bg)
  let lighter = max(l1, l2)
  let darker = min(l1, l2)
  return (lighter + 0.05) / (darker + 0.05)

# ── Types ──────────────────────────────────────────────────────────────────────

type
  TokenKind = enum
    tkKeyword, tkFunction, tkString, tkNumber, tkOperator, tkComment,
    tkType, tkVariable, tkPunctuation, tkEmpty

  Token = object
    text: string
    kind: TokenKind

  CellGrid = array[GridRows, array[GridCols, Token]]

  ShortcutScope = enum scopeLine, scopeFile, scopeProject
  Priority = enum priCritical, priHigh, priMedium, priLow
  SkillTier = enum tierFundamentals, tierPowerUser, tierLazyVim, tierWorkflowMaster
  ViewMode = enum vmWord, vmChar

  GameScreen = enum
    scrMainMenu, scrHelp, scrSkillTree, scrPracticeSelect,
    scrDrillPlaying, scrDrillCorrect, scrDrillWrong, scrDrillShowAnswer, scrDrillFeedback, scrDrillComplete,
    scrWorkflowPlaying, scrWorkflowStepDone, scrWorkflowComplete,
    scrPairPlaying, scrPairFeedback, scrPairComplete

  ShortcutStats = object
    shortcutId: int
    totalAttempts: int
    correctCount: int
    streak: int
    bestStreak: int
    lastSeen: float
    interval: float
    easeFactor: float

  DrillChallenge = object
    id: int
    description: string
    shortcut: string
    hint: string
    mnemonic: string
    grid: CellGrid
    cursorRow, cursorCol: int
    targetRow, targetCol: int
    scope: ShortcutScope
    priority: Priority
    tier: SkillTier

  WorkflowStep = object
    instruction: string
    shortcut: string
    cursorRow, cursorCol: int
    targetRow, targetCol: int

  WorkflowScenario = object
    name: string
    description: string
    grid: CellGrid
    steps: seq[WorkflowStep]

  PairQuestion = object
    id: int
    scenario: string
    choiceA: string
    choiceB: string
    correctChoice: char  # 'A' or 'B'
    explanationA: string
    explanationB: string
    mnemonic: string
    pairGroup: string  # e.g. "gd/gr" for re-test tracking

  PairMastery = object
    pairGroup: string
    totalAttempts: int
    correctCount: int
    retestQueue: seq[int]  # question IDs to re-test

  SkillNode = object
    shortcut: string
    name: string
    tier: SkillTier
    drillId: int
    mastered: bool  # >80% accuracy
    struggling: bool  # <60% accuracy

  Game = object
    screen: GameScreen
    score: int
    comboCount: int
    comboActive: bool
    # Drill mode
    drills: seq[DrillChallenge]
    drillQueue: seq[int]  # indices into drills
    drillIdx: int  # current position in drillQueue
    drillStats: seq[ShortcutStats]
    # Workflow mode
    workflows: seq[WorkflowScenario]
    currentWorkflow: int
    currentStep: int
    stepsCompleted: seq[bool]
    # Pair mode
    pairQuestions: seq[PairQuestion]
    pairQueue: seq[int]
    pairIdx: int
    pairMastery: seq[PairMastery]
    lastPairChoice: char
    # Skill tree
    skillNodes: seq[SkillNode]
    tierAccuracy: array[4, float]  # accuracy per tier
    tierUnlocked: array[4, bool]
    # Input
    inputBuffer: string
    inputTimer: float
    # Timers
    flashTimer: float
    autoAdvTimer: float
    feedbackTimer: float
    # Feedback data
    feedbackTyped: string
    feedbackCorrect: string
    feedbackMnemonic: string
    # View mode
    viewMode: ViewMode
    # XP system
    xp: int
    level: int
    levelUpTimer: float  # >0 means showing level-up animation
    # Session time
    sessionStart: float
    # Practice selection
    practiceSelected: seq[bool]    # per-drill toggle
    practiceTierFilter: int        # -1=all, 0-3=specific tier
    practiceScrollY: int           # scroll offset
    practiceMode: bool             # true when running a custom practice session
    # Random state
    rng: Rand
    # Procedural drill variant cache
    cachedDrill: DrillChallenge
    cachedDrillIdx: int  # which drillIdx this cache is for (-1 = none)

# ── VNode Layout Engine ──────────────────────────────────────────────────────

type
  Anchor = enum anchorStart, anchorCenter, anchorEnd

  EdgeInsets = object
    top, right, bottom, left: float32

  VStyle = object
    bgColor, fgColor, borderColor: Color
    borderWidth, cornerRadius: float32
    padding, margin: EdgeInsets
    minWidth, minHeight, maxWidth, maxHeight: float32
    flex: float32          # 0=fixed, >0=proportional fill
    alignH, alignV: Anchor
    opacity: float32       # 0.0-1.0

  VNodeKind = enum
    vnBox, vnRow, vnText, vnRect, vnRoundRect, vnSpacer, vnOverlay, vnClickable

  LayoutBox = object
    x, y, w, h: float32

  VNode = ref object
    style: VStyle
    layout: LayoutBox
    case kind: VNodeKind
    of vnBox, vnRow, vnOverlay:
      children: seq[VNode]
      gap: float32
    of vnText:
      text: string
      fontSz: int32
    of vnRect, vnRoundRect:
      fillColor, strokeColor: Color
      strokeWidth, radius: float32
    of vnSpacer:
      spacerW, spacerH: float32
    of vnClickable:
      child: VNode
      onClick: proc()

proc defaultStyle(): VStyle =
  VStyle(
    bgColor: Color(r: 0, g: 0, b: 0, a: 0),
    fgColor: Color(r: 240, g: 240, b: 255, a: 255),
    borderColor: Color(r: 0, g: 0, b: 0, a: 0),
    borderWidth: 0, cornerRadius: 0,
    padding: EdgeInsets(), margin: EdgeInsets(),
    minWidth: 0, minHeight: 0, maxWidth: 0, maxHeight: 0,
    flex: 0, alignH: anchorStart, alignV: anchorStart,
    opacity: 1.0)

# ── VNode Builder DSL ────────────────────────────────────────────────────────

proc vtext(s: string, size: int32 = 18, color: Color = Color(r: 240, g: 240, b: 255, a: 255)): VNode =
  result = VNode(kind: vnText, text: s, fontSz: size, style: defaultStyle())
  result.style.fgColor = color

proc vbox(children: varargs[VNode]): VNode =
  result = VNode(kind: vnBox, children: @children, gap: 0, style: defaultStyle())

proc vboxGap(gap: float32, children: varargs[VNode]): VNode =
  result = VNode(kind: vnBox, children: @children, gap: gap, style: defaultStyle())

proc vrow(children: varargs[VNode]): VNode =
  result = VNode(kind: vnRow, children: @children, gap: 0, style: defaultStyle())

proc vrowGap(gap: float32, children: varargs[VNode]): VNode =
  result = VNode(kind: vnRow, children: @children, gap: gap, style: defaultStyle())

proc vseparator(width: float32 = 0, thickness: float32 = 1, color: Color = Color(r: 58, g: 60, b: 82, a: 255)): VNode =
  result = VNode(kind: vnRect, fillColor: color, strokeColor: color,
                 strokeWidth: 0, radius: 0, style: defaultStyle())
  result.style.minHeight = thickness
  result.style.maxHeight = thickness
  if width > 0:
    result.style.minWidth = width
  else:
    result.style.flex = 1.0

proc vspacer(w: float32 = 0, h: float32 = 0): VNode =
  VNode(kind: vnSpacer, spacerW: w, spacerH: h, style: defaultStyle())

proc vroundRect(w, h, r: float32, fill: Color): VNode =
  result = VNode(kind: vnRoundRect, fillColor: fill, strokeColor: Color(r: 0, g: 0, b: 0, a: 0),
                 strokeWidth: 0, radius: r, style: defaultStyle())
  result.style.minWidth = w
  result.style.minHeight = h

proc vrect(w, h: float32, fill: Color): VNode =
  result = VNode(kind: vnRect, fillColor: fill, strokeColor: Color(r: 0, g: 0, b: 0, a: 0),
                 strokeWidth: 0, radius: 0, style: defaultStyle())
  result.style.minWidth = w
  result.style.minHeight = h

proc voverlay(children: varargs[VNode]): VNode =
  VNode(kind: vnOverlay, children: @children, gap: 0, style: defaultStyle())

proc vclickable(child: VNode, handler: proc()): VNode =
  VNode(kind: vnClickable, child: child, onClick: handler, style: defaultStyle())

# ── VNode Style Modifiers ────────────────────────────────────────────────────

proc withPadding(node: VNode, all: float32): VNode =
  node.style.padding = EdgeInsets(top: all, right: all, bottom: all, left: all)
  return node

proc withPaddingXY(node: VNode, x, y: float32): VNode =
  node.style.padding = EdgeInsets(top: y, right: x, bottom: y, left: x)
  return node

proc withBg(node: VNode, color: Color): VNode =
  node.style.bgColor = color
  return node

proc withFlex(node: VNode, flex: float32 = 1.0): VNode =
  node.style.flex = flex
  return node

proc withAlign(node: VNode, h, v: Anchor): VNode =
  node.style.alignH = h
  node.style.alignV = v
  return node

proc withAlignH(node: VNode, h: Anchor): VNode =
  node.style.alignH = h
  return node

proc withAlignV(node: VNode, v: Anchor): VNode =
  node.style.alignV = v
  return node

proc withOpacity(node: VNode, alpha: float32): VNode =
  node.style.opacity = alpha
  return node

proc withMinSize(node: VNode, w, h: float32): VNode =
  node.style.minWidth = w
  node.style.minHeight = h
  return node

proc withMaxSize(node: VNode, w, h: float32): VNode =
  node.style.maxWidth = w
  node.style.maxHeight = h
  return node

proc withBorder(node: VNode, color: Color, width: float32 = 1.0): VNode =
  node.style.borderColor = color
  node.style.borderWidth = width
  return node

proc withCornerRadius(node: VNode, r: float32): VNode =
  node.style.cornerRadius = r
  return node

proc withFgColor(node: VNode, color: Color): VNode =
  node.style.fgColor = color
  return node

# ── VNode Layout Engine (measure + place) ────────────────────────────────────

proc measure(node: VNode, availW, availH: float32) =
  let pad = node.style.padding
  let innerW = availW - pad.left - pad.right
  let innerH = availH - pad.top - pad.bottom

  case node.kind
  of vnText:
    let tw = float32(measureText(node.text, node.fontSz))
    let th = float32(node.fontSz)
    node.layout.w = tw + pad.left + pad.right
    node.layout.h = th + pad.top + pad.bottom

  of vnBox:
    var totalH: float32 = 0
    var maxW: float32 = 0
    for i, child in node.children:
      measure(child, innerW, innerH)
      totalH += child.layout.h
      if i > 0: totalH += node.gap
      maxW = max(maxW, child.layout.w)
    node.layout.w = maxW + pad.left + pad.right
    node.layout.h = totalH + pad.top + pad.bottom

  of vnRow:
    var totalW: float32 = 0
    var maxH: float32 = 0
    for i, child in node.children:
      measure(child, innerW, innerH)
      totalW += child.layout.w
      if i > 0: totalW += node.gap
      maxH = max(maxH, child.layout.h)
    node.layout.w = totalW + pad.left + pad.right
    node.layout.h = maxH + pad.top + pad.bottom

  of vnOverlay:
    var maxW: float32 = 0
    var maxH: float32 = 0
    for child in node.children:
      measure(child, innerW, innerH)
      maxW = max(maxW, child.layout.w)
      maxH = max(maxH, child.layout.h)
    node.layout.w = maxW + pad.left + pad.right
    node.layout.h = maxH + pad.top + pad.bottom

  of vnSpacer:
    node.layout.w = node.spacerW
    node.layout.h = node.spacerH

  of vnRect, vnRoundRect:
    node.layout.w = node.style.minWidth + pad.left + pad.right
    node.layout.h = node.style.minHeight + pad.top + pad.bottom

  of vnClickable:
    measure(node.child, innerW, innerH)
    node.layout.w = node.child.layout.w + pad.left + pad.right
    node.layout.h = node.child.layout.h + pad.top + pad.bottom

  # Apply min/max constraints
  if node.style.minWidth > 0: node.layout.w = max(node.layout.w, node.style.minWidth)
  if node.style.minHeight > 0: node.layout.h = max(node.layout.h, node.style.minHeight)
  if node.style.maxWidth > 0: node.layout.w = min(node.layout.w, node.style.maxWidth)
  if node.style.maxHeight > 0: node.layout.h = min(node.layout.h, node.style.maxHeight)

proc place(node: VNode, x, y, allocW, allocH: float32) =
  let pad = node.style.padding

  # Determine actual node size (use allocated size if flex)
  let nodeW = if node.style.flex > 0: allocW else: node.layout.w
  let nodeH = if node.style.flex > 0: allocH else: node.layout.h
  node.layout.w = nodeW
  node.layout.h = nodeH

  # Position within parent based on alignment
  node.layout.x = case node.style.alignH
    of anchorStart: x
    of anchorCenter: x + (allocW - nodeW) / 2
    of anchorEnd: x + allocW - nodeW
  node.layout.y = case node.style.alignV
    of anchorStart: y
    of anchorCenter: y + (allocH - nodeH) / 2
    of anchorEnd: y + allocH - nodeH

  let innerX = node.layout.x + pad.left
  let innerY = node.layout.y + pad.top
  let innerW = nodeW - pad.left - pad.right
  let innerH = nodeH - pad.top - pad.bottom

  case node.kind
  of vnBox:
    # Calculate flex distribution
    var fixedH: float32 = 0
    var totalFlex: float32 = 0
    var gapTotal = float32(max(node.children.len - 1, 0)) * node.gap
    for child in node.children:
      if child.style.flex > 0:
        totalFlex += child.style.flex
      else:
        fixedH += child.layout.h
    let availFlex = max(innerH - fixedH - gapTotal, 0)

    var cy = innerY
    for child in node.children:
      let childH = if child.style.flex > 0 and totalFlex > 0:
        availFlex * (child.style.flex / totalFlex)
      else:
        child.layout.h
      place(child, innerX, cy, innerW, childH)
      cy += child.layout.h + node.gap

  of vnRow:
    # Calculate flex distribution
    var fixedW: float32 = 0
    var totalFlex: float32 = 0
    var gapTotal = float32(max(node.children.len - 1, 0)) * node.gap
    for child in node.children:
      if child.style.flex > 0:
        totalFlex += child.style.flex
      else:
        fixedW += child.layout.w
    let availFlex = max(innerW - fixedW - gapTotal, 0)

    var cx = innerX
    for child in node.children:
      let childW = if child.style.flex > 0 and totalFlex > 0:
        availFlex * (child.style.flex / totalFlex)
      else:
        child.layout.w
      place(child, cx, innerY, childW, innerH)
      cx += child.layout.w + node.gap

  of vnOverlay:
    for child in node.children:
      place(child, innerX, innerY, innerW, innerH)

  of vnClickable:
    place(node.child, innerX, innerY, innerW, innerH)

  of vnText, vnRect, vnRoundRect, vnSpacer:
    discard  # leaf nodes, already positioned

# ── VNode Render ─────────────────────────────────────────────────────────────

proc render(node: VNode) =
  let lx = node.layout.x
  let ly = node.layout.y
  let lw = node.layout.w
  let lh = node.layout.h

  if node.style.opacity <= 0: return

  # Draw background
  if node.style.bgColor.a > 0:
    if node.style.cornerRadius > 0:
      drawRectangleRounded(
        Rectangle(x: lx, y: ly, width: lw, height: lh),
        node.style.cornerRadius, 4, node.style.bgColor)
    else:
      drawRectangle(int32(lx), int32(ly), int32(lw), int32(lh), node.style.bgColor)

  # Draw border
  if node.style.borderWidth > 0 and node.style.borderColor.a > 0:
    if node.style.cornerRadius > 0:
      drawRectangleRoundedLines(
        Rectangle(x: lx, y: ly, width: lw, height: lh),
        node.style.cornerRadius, 4, node.style.borderWidth, node.style.borderColor)
    else:
      drawRectangleLines(
        Rectangle(x: lx, y: ly, width: lw, height: lh),
        node.style.borderWidth, node.style.borderColor)

  case node.kind
  of vnText:
    let pad = node.style.padding
    drawText(node.text, int32(lx + pad.left), int32(ly + pad.top),
             node.fontSz, node.style.fgColor)

  of vnBox, vnRow, vnOverlay:
    for child in node.children:
      render(child)

  of vnRect:
    drawRectangle(int32(lx), int32(ly), int32(lw), int32(lh), node.fillColor)
    if node.strokeWidth > 0:
      drawRectangleLines(
        Rectangle(x: lx, y: ly, width: lw, height: lh),
        node.strokeWidth, node.strokeColor)

  of vnRoundRect:
    drawRectangleRounded(
      Rectangle(x: lx, y: ly, width: lw, height: lh),
      node.radius, 4, node.fillColor)
    if node.strokeWidth > 0:
      drawRectangleRoundedLines(
        Rectangle(x: lx, y: ly, width: lw, height: lh),
        node.radius, 4, node.strokeWidth, node.strokeColor)

  of vnSpacer:
    discard

  of vnClickable:
    render(node.child)

# ── VNode Hit Testing ────────────────────────────────────────────────────────

proc hitTest(node: VNode, mx, my: float32): bool =
  mx >= node.layout.x and mx < node.layout.x + node.layout.w and
  my >= node.layout.y and my < node.layout.y + node.layout.h

proc handleClicks(node: VNode, mx, my: float32) =
  if not hitTest(node, mx, my): return
  case node.kind
  of vnClickable:
    if not node.onClick.isNil:
      node.onClick()
  of vnBox, vnRow, vnOverlay:
    for child in node.children:
      handleClicks(child, mx, my)
  else:
    discard

# ── VNode Tree Utilities ────────────────────────────────────────────────────

proc mapTree(node: VNode, f: proc(n: VNode): VNode): VNode =
  let mapped = f(node)
  case mapped.kind
  of vnBox, vnRow, vnOverlay:
    for i in 0..<mapped.children.len:
      mapped.children[i] = mapTree(mapped.children[i], f)
  of vnClickable:
    mapped.child = mapTree(mapped.child, f)
  else:
    discard
  return mapped

proc layoutAndRender(tree: VNode, screenW, screenH: float32) =
  measure(tree, screenW, screenH)
  place(tree, 0, 0, screenW, screenH)
  render(tree)

# ── Category Theory Patterns ────────────────────────────────────────────────

type
  Lens[S, A] = object
    get: proc(s: S): A
    setter: proc(s: S, a: A): S

proc over[S, A](lens: Lens[S, A], s: S, f: proc(a: A): A): S =
  lens.setter(s, f(lens.get(s)))

# ── Event System Types ──────────────────────────────────────────────────────

type
  EventKind = enum
    evTick, evKeyPress, evCharInput, evMouseClick, evEscape, evTabToggle,
    evMenuSelect, evDrillAnswer, evPairChoice, evTimerExpired,
    evStartPractice, evToggleDrill, evFilterTier, evSelectAll, evDeselectAll

  Event = object
    case kind: EventKind
    of evTick: dt: float32
    of evKeyPress: key: KeyboardKey
    of evCharInput: ch: char
    of evMouseClick: mx, my: float32
    of evMenuSelect: menuIdx: int
    of evDrillAnswer:
      typed: string
      correct: bool
    of evPairChoice: choice: char
    of evToggleDrill: drillId: int
    of evFilterTier: tier: int
    of evEscape, evTabToggle, evTimerExpired, evStartPractice,
       evSelectAll, evDeselectAll: discard

  Reducer = proc(game: var Game, event: Event)

# ── Touch / Mobile Support ────────────────────────────────────────────────────

const KeyBarH = 64  # height of on-screen special key bar

var
  isTouchDevice: bool = false
  ctrlModActive: bool = false
  pendingSpecialKey: KeyboardKey = KeyboardKey.Null

# isTouchDevice is read from JS via EM_ASM at startup (see main)

proc clickedIn(x, y, w, h: float32): bool =
  if isMouseButtonPressed(MouseButton.Left):
    let pos = getMousePosition()
    return checkCollisionPointRec(pos, Rectangle(x: x, y: y, width: w, height: h))
  return false

proc isKeyOrTouch(key: KeyboardKey): bool =
  if isKeyPressed(key): return true
  if pendingSpecialKey == key:
    pendingSpecialKey = KeyboardKey.Null
    return true
  return false

# Soft keyboard bridge (Nim → JS via emscripten)
when defined(emscripten):
  proc showSoftKeyboard() =
    {.emit: """EM_ASM({ document.getElementById('text-capture').focus(); });""".}
  proc hideSoftKeyboard() =
    {.emit: """EM_ASM({ document.getElementById('text-capture').blur(); });""".}
else:
  proc showSoftKeyboard() = discard
  proc hideSoftKeyboard() = discard

# ── Token helpers ──────────────────────────────────────────────────────────────

proc tokenColor(kind: TokenKind): Color =
  case kind
  of tkKeyword: colMauve       # vivid purple
  of tkFunction: colBlue       # bold blue
  of tkString: colGreen        # electric green
  of tkNumber: colPeach        # orange
  of tkOperator: colSky        # sky blue
  of tkComment: colOverlay     # dimmed
  of tkType: colYellow         # gold
  of tkVariable: colText       # bright white
  of tkPunctuation: colSubtext # light silver
  of tkEmpty: colSurface1      # dark

proc kw(s: string): Token = Token(text: s, kind: tkKeyword)
proc fn(s: string): Token = Token(text: s, kind: tkFunction)
proc st(s: string): Token = Token(text: s, kind: tkString)
proc nm(s: string): Token = Token(text: s, kind: tkNumber)
proc op(s: string): Token = Token(text: s, kind: tkOperator)
proc cm(s: string): Token = Token(text: s, kind: tkComment)
proc ty(s: string): Token = Token(text: s, kind: tkType)
proc vr(s: string): Token = Token(text: s, kind: tkVariable)
proc pn(s: string): Token = Token(text: s, kind: tkPunctuation)
proc em(): Token = Token(text: "", kind: tkEmpty)

proc scopeColor(scope: ShortcutScope): Color =
  case scope
  of scopeLine: colTeal
  of scopeFile: colBlue
  of scopeProject: colMauve

proc scopeLabel(scope: ShortcutScope): string =
  case scope
  of scopeLine: "LINE"
  of scopeFile: "FILE"
  of scopeProject: "PROJECT"

proc priorityScore(pri: Priority): int =
  case pri
  of priCritical: 50
  of priHigh: 40
  of priMedium: 30
  of priLow: 20

proc tierLabel(tier: SkillTier): string =
  case tier
  of tierFundamentals: "Fundamentals"
  of tierPowerUser: "Power User"
  of tierLazyVim: "LazyVim"
  of tierWorkflowMaster: "Workflow Master"

proc tierColor(tier: SkillTier): Color =
  case tier
  of tierFundamentals: colGreen
  of tierPowerUser: colBlue
  of tierLazyVim: colMauve
  of tierWorkflowMaster: colYellow

# ── XP System ────────────────────────────────────────────────────────────────

const
  XpPerLevel = 150  # XP needed per level
  MaxLevel = 50
  LevelUpDuration = 2.0

proc xpForLevel(level: int): int = level * XpPerLevel

proc xpToNextLevel(game: Game): int =
  xpForLevel(game.level + 1) - game.xp

proc xpProgress(game: Game): float =
  ## 0.0 to 1.0 progress within current level
  let base = xpForLevel(game.level)
  let needed = XpPerLevel
  if needed <= 0: return 1.0
  return float(game.xp - base) / float(needed)

proc grantXp(game: var Game, amount: int) =
  game.xp += amount
  # Check level up
  while game.level < MaxLevel and game.xp >= xpForLevel(game.level + 1):
    game.level += 1
    game.levelUpTimer = LevelUpDuration

proc drillXpReward(pri: Priority, combo: bool): int =
  var base = case pri
    of priCritical: 25
    of priHigh: 20
    of priMedium: 15
    of priLow: 10
  if combo: base = int(float(base) * 1.5)
  return base

# ── Spaced Repetition System ──────────────────────────────────────────────────

proc initStats(drillCount: int): seq[ShortcutStats] =
  result = @[]
  for i in 0..<drillCount:
    result.add ShortcutStats(
      shortcutId: i, totalAttempts: 0, correctCount: 0,
      streak: 0, bestStreak: 0, lastSeen: 0.0,
      interval: 30.0, easeFactor: 2.5)

proc findStats(game: var Game, drillId: int): var ShortcutStats =
  for i in 0..<game.drillStats.len:
    if game.drillStats[i].shortcutId == drillId:
      return game.drillStats[i]
  # Shouldn't happen, but return first as fallback
  return game.drillStats[0]

proc recordAttempt(game: var Game, drillId: int, correct: bool, sessionTime: float) =
  var stats = addr game.findStats(drillId)
  stats.totalAttempts += 1
  stats.lastSeen = sessionTime
  if correct:
    stats.correctCount += 1
    stats.streak += 1
    if stats.streak > stats.bestStreak:
      stats.bestStreak = stats.streak
    # SM-2-like: grow interval
    if stats.interval < 60.0:
      stats.interval = 60.0
    elif stats.interval < 300.0:
      stats.interval = 300.0
    else:
      stats.interval = stats.interval * stats.easeFactor
    stats.easeFactor = min(stats.easeFactor + 0.1, 3.0)
  else:
    stats.streak = 0
    stats.interval = 30.0  # reset to 30s
    stats.easeFactor = max(stats.easeFactor - 0.2, 1.3)

proc drillAccuracy(stats: ShortcutStats): float =
  if stats.totalAttempts == 0: return 0.0
  return stats.correctCount.float / stats.totalAttempts.float

proc buildDrillQueue(game: var Game, sessionTime: float, filter: seq[bool] = @[]) =
  ## Sort drills by urgency: <60% accuracy first, then overdue, then unseen
  ## If filter is non-empty, only include drills where filter[i] == true
  type DrillSort = tuple[urgency: int, overdue: float, idx: int]
  var sortable: seq[DrillSort] = @[]
  let useFilter = filter.len > 0

  for i in 0..<game.drills.len:
    # If filter is provided, use it (skip tier gate checks)
    if useFilter:
      if i >= filter.len or not filter[i]:
        continue
    else:
      # Only include drills from unlocked tiers
      let tier = game.drills[i].tier
      if not game.tierUnlocked[ord(tier)]:
        continue
    let stats = game.drillStats[i]
    let acc = drillAccuracy(stats)
    var urgency = 0
    if stats.totalAttempts > 0 and acc < 0.6:
      urgency = 3  # highest priority: struggling
    elif stats.totalAttempts == 0:
      urgency = 1  # unseen
    elif sessionTime - stats.lastSeen > stats.interval:
      urgency = 2  # overdue
    else:
      urgency = 0  # not due yet

    let overdue = if stats.totalAttempts > 0:
      sessionTime - stats.lastSeen - stats.interval
    else:
      1000.0  # unseen gets high overdue

    sortable.add (urgency: urgency, overdue: overdue, idx: i)

  sortable.sort(proc(a, b: DrillSort): int =
    if a.urgency != b.urgency: return b.urgency - a.urgency
    if a.overdue > b.overdue: return -1
    if a.overdue < b.overdue: return 1
    return 0)

  game.drillQueue = @[]
  for i in 0..<min(sortable.len, MaxDrillQueue):
    game.drillQueue.add sortable[i].idx
  game.drillIdx = 0

proc requeueDrill(game: var Game, drillIdx: int) =
  ## Insert the failed drill 2 positions ahead in queue
  let insertPos = min(game.drillIdx + 2, game.drillQueue.len)
  game.drillQueue.insert(drillIdx, insertPos)

proc findPairMastery(game: var Game, pairGroup: string): var PairMastery =
  for i in 0..<game.pairMastery.len:
    if game.pairMastery[i].pairGroup == pairGroup:
      return game.pairMastery[i]
  return game.pairMastery[0]

proc recordPairAttempt(game: var Game, questionId: int, correct: bool) =
  let q = game.pairQuestions[questionId]
  var mastery = addr game.findPairMastery(q.pairGroup)
  mastery.totalAttempts += 1
  if correct:
    mastery.correctCount += 1
  else:
    # Find opposite pair member and queue it for re-test
    for i in 0..<game.pairQuestions.len:
      if game.pairQuestions[i].pairGroup == q.pairGroup and i != questionId:
        # Insert re-test 2 positions ahead
        let insertPos = min(game.pairIdx + 2, game.pairQueue.len)
        game.pairQueue.insert(i, insertPos)
        break

proc buildPairQueue(game: var Game) =
  game.pairQueue = @[]
  for i in 0..<game.pairQuestions.len:
    game.pairQueue.add i
  game.pairIdx = 0

proc updateTierAccuracy(game: var Game) =
  var tierAttempts: array[4, int]
  var tierCorrect: array[4, int]
  for i in 0..<game.drills.len:
    let t = ord(game.drills[i].tier)
    let s = game.drillStats[i]
    tierAttempts[t] += s.totalAttempts
    tierCorrect[t] += s.correctCount
  for t in 0..3:
    if tierAttempts[t] > 0:
      game.tierAccuracy[t] = tierCorrect[t].float / tierAttempts[t].float
    else:
      game.tierAccuracy[t] = 0.0

proc checkTierUnlock(game: var Game) =
  ## Tier 1 always unlocked; subsequent tiers unlock at 80% on previous
  game.tierUnlocked[0] = true
  for t in 1..3:
    if not game.tierUnlocked[t] and game.tierAccuracy[t - 1] >= TierUnlockThreshold:
      game.tierUnlocked[t] = true

# ── CHALLENGE DATA PLACEHOLDER ────────────────────────────────────────────────
# initDrills(), initWorkflows(), initPairQuestions(), initPairMastery() go here
# ── Challenge Data ─────────────────────────────────────────────────────────────

proc initDrills(): seq[DrillChallenge] =
  result = @[]

  # === TIER 1: FUNDAMENTALS ===

  result.add DrillChallenge(id: 0,
    description: "Move forward one word", shortcut: "w",
    hint: "Press w to jump to the next word", mnemonic: "w = word forward",
    scope: scopeLine, priority: priMedium, tier: tierFundamentals,
    grid: [
      [kw("let"), vr("x"), op("="), nm("42"), pn(";"), em(), em(), cm("// init")],
      [kw("let"), vr("y"), op("="), nm("10"), pn(";"), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("print"), pn("("), vr("x"), pn(")"), pn(";"), em(), em()],
      [em(), fn("print"), pn("("), vr("y"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// end"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 1)

  result.add DrillChallenge(id: 1,
    description: "Move backward one word", shortcut: "b",
    hint: "Press b to jump back one word", mnemonic: "b = back word",
    scope: scopeLine, priority: priMedium, tier: tierFundamentals,
    grid: [
      [kw("const"), vr("MAX"), op("="), nm("100"), pn(";"), em(), em(), em()],
      [kw("let"), vr("buf"), op("="), fn("alloc"), pn("("), vr("MAX"), pn(")"), pn(";")],
      [kw("if"), vr("buf"), op("!="), kw("nil"), pn("{"), em(), em(), em()],
      [em(), fn("free"), pn("("), vr("buf"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// mem"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 5, targetRow: 1, targetCol: 4)

  result.add DrillChallenge(id: 2,
    description: "Jump to first line", shortcut: "gg",
    hint: "Press gg to go to line 1", mnemonic: "gg = go go top",
    scope: scopeFile, priority: priMedium, tier: tierFundamentals,
    grid: [
      [cm("//hdr"), em(), em(), em(), em(), em(), em(), em()],
      [kw("use"), vr("std"), op("::"), vr("io"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("s"), op("="), st("\"hi\""), pn(";"), em(), em()],
      [em(), fn("println"), pn("("), st("\"{s}\""), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 5, cursorCol: 1, targetRow: 0, targetCol: 0)

  result.add DrillChallenge(id: 3,
    description: "Jump to last line", shortcut: "G",
    hint: "Press G to go to last line", mnemonic: "G = big jump to bottom",
    scope: scopeFile, priority: priLow, tier: tierFundamentals,
    grid: [
      [kw("import"), vr("os"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("def"), fn("run"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), vr("path"), op("="), st("\"/tmp\""), em(), em(), em(), em()],
      [em(), fn("print"), pn("("), vr("path"), pn(")"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("#done"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 7, targetCol: 0)

  result.add DrillChallenge(id: 4,
    description: "End of line", shortcut: "$",
    hint: "Press $ to jump to end of line", mnemonic: "$ = end of line (like regex)",
    scope: scopeLine, priority: priMedium, tier: tierFundamentals,
    grid: [
      [kw("fn"), fn("add"), pn("("), vr("a"), pn(","), vr("b"), pn(")"), pn("{")],
      [em(), kw("return"), vr("a"), op("+"), vr("b"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("sum"), op("="), fn("add"), pn("("), nm("1"), nm("2"), pn(")")],
      [fn("print"), pn("("), vr("sum"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// math"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 7)

  result.add DrillChallenge(id: 5,
    description: "Start of line", shortcut: "0",
    hint: "Press 0 to go to column zero", mnemonic: "0 = zero position",
    scope: scopeLine, priority: priMedium, tier: tierFundamentals,
    grid: [
      [kw("struct"), ty("Vec3"), pn("{"), em(), em(), em(), em(), em()],
      [em(), vr("x"), pn(":"), ty("f64"), pn(","), em(), em(), em()],
      [em(), vr("y"), pn(":"), ty("f64"), pn(","), em(), em(), em()],
      [em(), vr("z"), pn(":"), ty("f64"), pn(","), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// 3d"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 4, targetRow: 2, targetCol: 0)

  result.add DrillChallenge(id: 6,
    description: "Previous paragraph", shortcut: "{",
    hint: "Press { to jump to previous blank line", mnemonic: "{ = paragraph up",
    scope: scopeFile, priority: priLow, tier: tierFundamentals,
    grid: [
      [kw("import"), vr("sys"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("def"), fn("foo"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), vr("x"), op("="), nm("1"), em(), em(), em(), em()],
      [em(), fn("print"), pn("("), vr("x"), pn(")"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("def"), fn("bar"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), kw("pass"), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 6, cursorCol: 0, targetRow: 5, targetCol: 0)

  result.add DrillChallenge(id: 7,
    description: "Next paragraph", shortcut: "}",
    hint: "Press } to jump to next blank line", mnemonic: "} = paragraph down",
    scope: scopeFile, priority: priLow, tier: tierFundamentals,
    grid: [
      [kw("fn"), fn("init"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("a"), op("="), nm("0"), pn(";"), em(), em()],
      [em(), kw("let"), vr("b"), op("="), nm("1"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("done"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("exit"), pn("("), nm("0"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 4, targetCol: 0)

  result.add DrillChallenge(id: 8,
    description: "Match bracket", shortcut: "%",
    hint: "Press % to jump to matching bracket", mnemonic: "% toggles between pairs",
    scope: scopeFile, priority: priMedium, tier: tierFundamentals,
    grid: [
      [kw("fn"), fn("calc"), pn("("), vr("n"), pn(":"), ty("i32"), pn(")"), pn("{")],
      [em(), kw("if"), vr("n"), op(">"), nm("0"), pn("{"), em(), em()],
      [em(), em(), fn("run"), pn("("), vr("n"), pn(")"), pn(";"), em()],
      [em(), pn("}"), kw("else"), pn("{"), em(), em(), em(), em()],
      [em(), em(), fn("stop"), pn("("), pn(")"), pn(";"), em(), em()],
      [em(), pn("}"), em(), em(), em(), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 7, targetRow: 6, targetCol: 0)

  result.add DrillChallenge(id: 9,
    description: "Find char forward", shortcut: "f",
    hint: "Press f then the character to find", mnemonic: "f = find forward on line",
    scope: scopeLine, priority: priHigh, tier: tierFundamentals,
    grid: [
      [kw("let"), vr("name"), op("="), st("\"alice\""), pn(";"), em(), em(), em()],
      [kw("let"), vr("age"), op("="), nm("30"), pn(";"), em(), em(), em()],
      [kw("let"), vr("city"), op("="), st("\"NYC\""), pn(";"), em(), em(), em()],
      [fn("print"), pn("("), vr("name"), pn(","), vr("age"), pn(")"), pn(";"), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// usr"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 4)

  result.add DrillChallenge(id: 10,
    description: "Till char forward", shortcut: "t",
    hint: "Press t then char to stop just before it", mnemonic: "t = till (stop before)",
    scope: scopeLine, priority: priHigh, tier: tierFundamentals,
    grid: [
      [vr("data"), op("."), fn("push"), pn("("), nm("42"), pn(")"), pn(";"), em()],
      [vr("data"), op("."), fn("pop"), pn("("), pn(")"), pn(";"), em(), em()],
      [vr("data"), op("."), fn("sort"), pn("("), pn(")"), pn(";"), em(), em()],
      [kw("let"), vr("len"), op("="), vr("data"), op("."), fn("len"), pn("("), pn(")")],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// vec"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 3)

  result.add DrillChallenge(id: 11,
    description: "End of word", shortcut: "e",
    hint: "Press e to move to end of current word", mnemonic: "e = end of word",
    scope: scopeLine, priority: priLow, tier: tierFundamentals,
    grid: [
      [kw("var"), vr("count"), op("="), nm("0"), pn(";"), em(), em(), em()],
      [kw("while"), vr("count"), op("<"), nm("10"), pn("{"), em(), em(), em()],
      [em(), vr("count"), op("+="), nm("1"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [fn("print"), pn("("), vr("count"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//loop"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 0, targetRow: 1, targetCol: 1)

  result.add DrillChallenge(id: 12,
    description: "First non-blank", shortcut: "^",
    hint: "Press ^ to jump to first non-blank character", mnemonic: "^ = first real character",
    scope: scopeLine, priority: priLow, tier: tierFundamentals,
    grid: [
      [kw("fn"), fn("render"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), em(), kw("let"), vr("w"), op("="), nm("800"), pn(";"), em()],
      [em(), em(), kw("let"), vr("h"), op("="), nm("600"), pn(";"), em()],
      [em(), em(), fn("draw"), pn("("), vr("w"), vr("h"), pn(")"), pn(";")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// gfx"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 6, targetRow: 1, targetCol: 2)

  # === TIER 2: POWER USER ===

  result.add DrillChallenge(id: 13,
    description: "Delete line", shortcut: "dd",
    hint: "Press dd to delete the entire current line", mnemonic: "dd = delete whole line",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("clean"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("tmp"), op("="), nm("0"), pn(";"), em(), cm("//del")],
      [em(), fn("remove"), pn("("), st("\"/tmp\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("flush"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 1, targetRow: 1, targetCol: 0)

  result.add DrillChallenge(id: 14,
    description: "Yank line", shortcut: "yy",
    hint: "Press yy to copy the entire current line", mnemonic: "yy = yank (copy) line",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("const"), vr("PI"), op("="), nm("3.14"), pn(";"), em(), em(), em()],
      [kw("const"), vr("TAU"), op("="), nm("6.28"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("area"), pn("("), vr("r"), pn(":"), ty("f64"), pn(")"), pn("{")],
      [em(), kw("return"), vr("PI"), op("*"), vr("r"), op("*"), vr("r"), pn(";")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//math"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 0)

  result.add DrillChallenge(id: 15,
    description: "Change inner word", shortcut: "ciw",
    hint: "Press ciw to replace the word under cursor", mnemonic: "change inner word",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("oldName"), op("="), st("\"test\""), pn(";"), em(), em(), em()],
      [fn("process"), pn("("), vr("oldName"), pn(")"), pn(";"), em(), em(), em()],
      [fn("log"), pn("("), vr("oldName"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// fix"), cm("name"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1)

  result.add DrillChallenge(id: 16,
    description: "Delete to EOL", shortcut: "D",
    hint: "Press D to delete from cursor to end of line", mnemonic: "D = delete rest of line",
    scope: scopeLine, priority: priLow, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("cfg"), op("="), fn("load"), pn("("), st("\"a.cfg\""), pn(")"), pn(";")],
      [kw("let"), vr("out"), op("="), fn("parse"), pn("("), vr("cfg"), pn(")"), cm("//rm")],
      [fn("save"), pn("("), vr("out"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// io"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 4, targetRow: 1, targetCol: 7)

  result.add DrillChallenge(id: 17,
    description: "Paste after", shortcut: "p",
    hint: "Press p to paste after the cursor", mnemonic: "p = put after cursor",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("a"), op("="), nm("1"), pn(";"), em(), em(), em()],
      [kw("let"), vr("b"), op("="), nm("2"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("c"), op("="), vr("a"), op("+"), vr("b"), pn(";"), em()],
      [fn("print"), pn("("), vr("c"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//calc"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 0, targetRow: 3, targetCol: 0)

  result.add DrillChallenge(id: 18,
    description: "Visual line", shortcut: "V",
    hint: "Press V to select the entire line visually", mnemonic: "V = Visual entire Line",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("swap"), pn("("), vr("a"), pn(","), vr("b"), pn(")"), pn("{")],
      [em(), kw("let"), vr("t"), op("="), vr("a"), pn(";"), em(), em()],
      [em(), vr("a"), op("="), vr("b"), pn(";"), em(), em(), em()],
      [em(), vr("b"), op("="), vr("t"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//swap"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 1, targetRow: 1, targetCol: 0)

  result.add DrillChallenge(id: 19,
    description: "Visual char", shortcut: "v",
    hint: "Press v to start character-wise visual selection", mnemonic: "v = visual character",
    scope: scopeLine, priority: priLow, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("msg"), op("="), st("\"hello\""), pn(";"), em(), em(), em()],
      [kw("let"), vr("len"), op("="), vr("msg"), op("."), fn("len"), pn("("), pn(")")],
      [kw("if"), vr("len"), op(">"), nm("0"), pn("{"), em(), em(), em()],
      [em(), fn("send"), pn("("), vr("msg"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// net"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 3, targetRow: 0, targetCol: 4)

  result.add DrillChallenge(id: 20,
    description: "Visual block", shortcut: "<C-v>",
    hint: "Press Ctrl+V for column/block visual mode", mnemonic: "Ctrl+V = column select",
    scope: scopeFile, priority: priMedium, tier: tierPowerUser,
    grid: [
      [em(), vr("one"), op("="), nm("1"), pn(";"), em(), em(), em()],
      [em(), vr("two"), op("="), nm("2"), pn(";"), em(), em(), em()],
      [em(), vr("tri"), op("="), nm("3"), pn(";"), em(), em(), em()],
      [em(), vr("qad"), op("="), nm("4"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// col"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 3, targetCol: 1)

  result.add DrillChallenge(id: 21,
    description: "Search forward", shortcut: "/",
    hint: "Press / then type your search term", mnemonic: "/ = search like Cmd+F",
    scope: scopeFile, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("alpha"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("beta"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("beta"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("gamma"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("gamma"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 3, targetCol: 1)

  result.add DrillChallenge(id: 22,
    description: "Search backward", shortcut: "?",
    hint: "Press ? to search backwards", mnemonic: "? = search backwards",
    scope: scopeFile, priority: priLow, tier: tierPowerUser,
    grid: [
      [kw("def"), fn("first"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), fn("log"), pn("("), st("\"a\""), pn(")"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("def"), fn("second"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), fn("log"), pn("("), st("\"b\""), pn(")"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("def"), fn("third"), pn("("), pn(")"), pn(":"), em(), em(), em()],
      [em(), fn("log"), pn("("), st("\"c\""), pn(")"), em(), em(), em()]
    ],
    cursorRow: 6, cursorCol: 0, targetRow: 3, targetCol: 0)

  result.add DrillChallenge(id: 23,
    description: "Search word under cursor", shortcut: "*",
    hint: "Press * to find all occurrences of current word", mnemonic: "* = star finds all copies",
    scope: scopeFile, priority: priCritical, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("count"), op("="), nm("0"), pn(";"), em(), em(), em()],
      [vr("count"), op("+="), nm("1"), pn(";"), em(), em(), em(), em()],
      [fn("print"), pn("("), vr("count"), pn(")"), pn(";"), em(), em(), em()],
      [vr("count"), op("="), nm("0"), pn(";"), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// cnt"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 1, targetCol: 0)

  result.add DrillChallenge(id: 24,
    description: "Next match", shortcut: "n",
    hint: "Press n to jump to the next search match", mnemonic: "n = next match forward",
    scope: scopeFile, priority: priCritical, tier: tierPowerUser,
    grid: [
      [kw("for"), vr("i"), kw("in"), nm("0"), op(".."), nm("10"), pn("{"), em()],
      [em(), kw("if"), vr("i"), op("%"), nm("2"), op("=="), nm("0"), pn("{")],
      [em(), em(), fn("even"), pn("("), vr("i"), pn(")"), pn(";"), em()],
      [em(), pn("}"), kw("else"), pn("{"), em(), em(), em(), em()],
      [em(), em(), fn("odd"), pn("("), vr("i"), pn(")"), pn(";"), em()],
      [em(), pn("}"), em(), em(), em(), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 4, targetRow: 4, targetCol: 4)

  result.add DrillChallenge(id: 25,
    description: "Previous match", shortcut: "N",
    hint: "Press N to jump to previous search match", mnemonic: "N = Next match backward",
    scope: scopeFile, priority: priCritical, tier: tierPowerUser,
    grid: [
      [vr("buf"), op("."), fn("write"), pn("("), st("\"A\""), pn(")"), pn(";"), em()],
      [vr("buf"), op("."), fn("flush"), pn("("), pn(")"), pn(";"), em(), em()],
      [vr("buf"), op("."), fn("write"), pn("("), st("\"B\""), pn(")"), pn(";"), em()],
      [vr("buf"), op("."), fn("flush"), pn("("), pn(")"), pn(";"), em(), em()],
      [vr("buf"), op("."), fn("close"), pn("("), pn(")"), pn(";"), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// buf"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 4, cursorCol: 0, targetRow: 2, targetCol: 0)

  result.add DrillChallenge(id: 26,
    description: "Search word backward", shortcut: "#",
    hint: "Press # to search current word backwards", mnemonic: "# = reverse star search",
    scope: scopeFile, priority: priHigh, tier: tierPowerUser,
    grid: [
      [kw("let"), vr("val"), op("="), fn("read"), pn("("), pn(")"), pn(";"), em()],
      [fn("check"), pn("("), vr("val"), pn(")"), pn(";"), em(), em(), em()],
      [fn("store"), pn("("), vr("val"), pn(")"), pn(";"), em(), em(), em()],
      [fn("print"), pn("("), vr("val"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// val"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 3, cursorCol: 2, targetRow: 2, targetCol: 2)

  result.add DrillChallenge(id: 27,
    description: "Repeat f/t same direction", shortcut: ";",
    hint: "Press ; to repeat last f or t in same direction", mnemonic: "; = semicolon same way",
    scope: scopeLine, priority: priHigh, tier: tierPowerUser,
    grid: [
      [vr("a"), pn(","), vr("b"), pn(","), vr("c"), pn(","), vr("d"), pn(";")],
      [fn("use"), pn("("), vr("a"), vr("b"), vr("c"), vr("d"), pn(")"), pn(";")],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// csv"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 4)

  result.add DrillChallenge(id: 28,
    description: "Repeat f/t reverse", shortcut: ",",
    hint: "Press , to repeat last f or t in reverse direction", mnemonic: ", = comma reverse way",
    scope: scopeLine, priority: priHigh, tier: tierPowerUser,
    grid: [
      [vr("x"), op("+"), vr("y"), op("+"), vr("z"), op("+"), vr("w"), pn(";")],
      [kw("let"), vr("sum"), op("="), vr("x"), op("+"), vr("y"), pn(";"), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// add"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 6, targetRow: 0, targetCol: 2)

  result.add DrillChallenge(id: 29,
    description: "Half page down", shortcut: "<C-d>",
    hint: "Press Ctrl+D to scroll down half a page", mnemonic: "Ctrl+d = down half page",
    scope: scopeFile, priority: priHigh, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("a"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("b"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("c"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("d"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("e"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("f"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("g"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("h"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 4, targetCol: 0)

  result.add DrillChallenge(id: 30,
    description: "Half page up", shortcut: "<C-u>",
    hint: "Press Ctrl+U to scroll up half a page", mnemonic: "Ctrl+u = up half page",
    scope: scopeFile, priority: priHigh, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("p1"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p2"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p3"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p4"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p5"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p6"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p7"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [kw("fn"), fn("p8"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()]
    ],
    cursorRow: 7, cursorCol: 0, targetRow: 3, targetCol: 0)

  result.add DrillChallenge(id: 31,
    description: "Jump back in history", shortcut: "<C-o>",
    hint: "Press Ctrl+O to go to older cursor position", mnemonic: "o = older position",
    scope: scopeFile, priority: priCritical, tier: tierPowerUser,
    grid: [
      [kw("use"), vr("http"), op("::"), ty("Client"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("fetch"), pn("("), vr("url"), pn(":"), ty("Str"), pn(")"), pn("{")],
      [em(), kw("let"), vr("c"), op("="), ty("Client"), op("::"), fn("new"), pn("(")],
      [em(), pn(")"), pn(";"), em(), em(), em(), em(), em()],
      [em(), vr("c"), op("."), fn("get"), pn("("), vr("url"), pn(")"), pn(";")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 5, cursorCol: 3, targetRow: 2, targetCol: 1)

  result.add DrillChallenge(id: 32,
    description: "Jump forward in history", shortcut: "<C-i>",
    hint: "Press Ctrl+I to go to newer cursor position", mnemonic: "i = into next position",
    scope: scopeFile, priority: priCritical, tier: tierPowerUser,
    grid: [
      [kw("class"), ty("Node"), pn("{"), em(), em(), em(), em(), em()],
      [em(), vr("val"), pn(":"), ty("i32"), pn(","), em(), em(), em()],
      [em(), vr("next"), pn(":"), ty("Option"), op("<"), ty("Node"), op(">"), pn(",")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("impl"), ty("Node"), pn("{"), em(), em(), em(), em(), em()],
      [em(), kw("fn"), fn("new"), pn("("), vr("v"), pn(":"), ty("i32"), pn(")")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 5, targetCol: 1)

  result.add DrillChallenge(id: 33,
    description: "Toggle line comment", shortcut: "gcc",
    hint: "Press gcc to comment/uncomment current line", mnemonic: "gcc = go comment comment",
    scope: scopeLine, priority: priHigh, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("debug"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("print"), pn("("), st("\"dbg\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("trace"), pn("("), st("\"t1\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("dump"), pn("("), st("\"mem\""), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// dbg"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 1, targetRow: 2, targetCol: 0)

  result.add DrillChallenge(id: 34,
    description: "Toggle block comment", shortcut: "gbc",
    hint: "Press gbc to toggle block comment", mnemonic: "gbc = go block comment",
    scope: scopeLine, priority: priMedium, tier: tierPowerUser,
    grid: [
      [kw("fn"), fn("init"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("a"), op("="), fn("setup"), pn("("), pn(")"), pn(";")],
      [em(), kw("let"), vr("b"), op("="), fn("config"), pn("("), pn(")"), pn(";")],
      [em(), kw("let"), vr("c"), op("="), fn("start"), pn("("), pn(")"), pn(";")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//init"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 1, targetRow: 3, targetCol: 1)

  # === TIER 3: LAZYVIM ===

  result.add DrillChallenge(id: 35,
    description: "Go to definition", shortcut: "gd",
    hint: "Press gd to jump to where the symbol is defined", mnemonic: "d = definition — where it's built",
    scope: scopeProject, priority: priCritical, tier: tierLazyVim,
    grid: [
      [kw("fn"), fn("parse"), pn("("), vr("s"), pn(":"), ty("Str"), pn(")"), ty("Res")],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("r"), op("="), fn("parse"), pn("("), st("\"hi\""), pn(")")],
      [em(), kw("match"), vr("r"), pn("{"), em(), em(), em(), em()],
      [em(), em(), ty("Ok"), pn("("), vr("v"), pn(")"), op("=>"), fn("use")],
      [em(), em(), ty("Err"), pn("("), vr("e"), pn(")"), op("=>"), fn("log")],
      [em(), pn("}"), pn("}"), em(), em(), em(), em(), em()]
    ],
    cursorRow: 3, cursorCol: 4, targetRow: 0, targetCol: 1)

  result.add DrillChallenge(id: 36,
    description: "Go to references", shortcut: "gr",
    hint: "Press gr to see all places this symbol is used", mnemonic: "r = references — who uses it",
    scope: scopeProject, priority: priCritical, tier: tierLazyVim,
    grid: [
      [kw("fn"), fn("helper"), pn("("), pn(")"), pn("{"), pn("}"), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("run"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("helper"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [em(), fn("helper"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//refs"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 3, targetCol: 1)

  result.add DrillChallenge(id: 37,
    description: "Hover docs", shortcut: "K",
    hint: "Press K to see documentation for symbol under cursor", mnemonic: "K = knowledge hover",
    scope: scopeFile, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("use"), vr("std"), op("::"), vr("fs"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("load"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("f"), op("="), vr("fs"), op("::"), fn("read"), pn("(")],
      [em(), em(), st("\"data\""), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 3, cursorCol: 6, targetRow: 3, targetCol: 6)

  result.add DrillChallenge(id: 38,
    description: "Next diagnostic", shortcut: "]d",
    hint: "Press ]d to jump to the next error/warning", mnemonic: "]d = next diagnostic",
    scope: scopeFile, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("let"), vr("x"), op("="), nm("10"), pn(";"), em(), em(), cm("//err")],
      [kw("let"), vr("y"), op("="), vr("x"), op("/"), nm("0"), pn(";"), cm("//warn")],
      [kw("let"), vr("z"), op("="), vr("y"), op("+"), nm("1"), pn(";"), em()],
      [fn("print"), pn("("), vr("z"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// fix"), cm("divby0"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 1, targetCol: 5)

  result.add DrillChallenge(id: 39,
    description: "Prev diagnostic", shortcut: "[d",
    hint: "Press [d to jump to the previous error/warning", mnemonic: "[d = prev diagnostic",
    scope: scopeFile, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("fn"), fn("oops"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("a"), pn(":"), ty("u8"), op("="), nm("256"), pn(";")],
      [em(), kw("let"), vr("b"), op("="), vr("a"), op("+"), nm("1"), pn(";")],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//over"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 3, targetRow: 1, targetCol: 6)

  result.add DrillChallenge(id: 40,
    description: "Find file", shortcut: "<leader>ff",
    hint: "Press Space f f to open file finder", mnemonic: "Space f f = find files",
    scope: scopeProject, priority: priMedium, tier: tierLazyVim,
    grid: [
      [cm("//src/"), em(), em(), em(), em(), em(), em(), em()],
      [cm("//main"), cm(".rs"), em(), em(), em(), em(), em(), em()],
      [cm("//lib"), cm(".rs"), em(), em(), em(), em(), em(), em()],
      [cm("//util"), cm(".rs"), em(), em(), em(), em(), em(), em()],
      [cm("//test"), cm(".rs"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//find"), cm("file"), cm("above"), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 3, targetCol: 0)

  result.add DrillChallenge(id: 41,
    description: "File explorer", shortcut: "<leader>e",
    hint: "Press Space e to toggle the file explorer", mnemonic: "Space e = explorer tree",
    scope: scopeProject, priority: priLow, tier: tierLazyVim,
    grid: [
      [cm("//proj"), em(), em(), em(), em(), em(), em(), em()],
      [cm("// src"), em(), em(), em(), em(), em(), em(), em()],
      [cm("//  +"), cm("app"), em(), em(), em(), em(), em(), em()],
      [cm("//  +"), cm("lib"), em(), em(), em(), em(), em(), em()],
      [cm("// doc"), em(), em(), em(), em(), em(), em(), em()],
      [cm("// cfg"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 0)

  result.add DrillChallenge(id: 42,
    description: "Grep project", shortcut: "<leader>sg",
    hint: "Press Space s g to search text across all files", mnemonic: "Space s g = search grep (dumb text)",
    scope: scopeProject, priority: priHigh, tier: tierLazyVim,
    grid: [
      [cm("//TODO"), cm("fix"), cm("auth"), em(), em(), em(), em(), em()],
      [kw("fn"), fn("auth"), pn("("), vr("tok"), pn(":"), ty("Str"), pn(")"), pn("{")],
      [em(), kw("if"), vr("tok"), op("=="), st("\"\""), pn("{"), em(), em()],
      [em(), em(), kw("return"), kw("false"), pn(";"), em(), em(), em()],
      [em(), pn("}"), em(), em(), em(), em(), em(), em()],
      [em(), kw("return"), fn("verify"), pn("("), vr("tok"), pn(")"), pn(";"), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 1, targetCol: 1)

  result.add DrillChallenge(id: 43,
    description: "Diagnostics list", shortcut: "<leader>xx",
    hint: "Press Space x x to show all diagnostics", mnemonic: "Space x x = error list",
    scope: scopeProject, priority: priLow, tier: tierLazyVim,
    grid: [
      [kw("fn"), fn("bad1"), pn("("), pn(")"), pn("{"), vr("x"), pn(";"), pn("}")],
      [kw("fn"), fn("bad2"), pn("("), pn(")"), pn("{"), vr("y"), pn(";"), pn("}")],
      [kw("fn"), fn("bad3"), pn("("), pn(")"), pn("{"), vr("z"), pn(";"), pn("}")],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// 3"), cm("errors"), cm("above"), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 5)

  result.add DrillChallenge(id: 44,
    description: "Code action", shortcut: "<leader>ca",
    hint: "Press Space c a for quick fixes and refactors", mnemonic: "Space c a = code action / quick fix",
    scope: scopeFile, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("use"), vr("std"), op("::"), vr("fmt"), pn(";"), em(), em(), cm("//unused")],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("x"), op("="), nm("42"), pn(";"), em(), em()],
      [em(), fn("println"), pn("("), st("\"{x}\""), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 3, targetRow: 0, targetCol: 3)

  result.add DrillChallenge(id: 45,
    description: "Rename symbol", shortcut: "<leader>cr",
    hint: "Press Space c r to rename a symbol everywhere", mnemonic: "Space c r = code rename everywhere",
    scope: scopeProject, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("fn"), fn("getData"), pn("("), pn(")"), ty("Vec"), pn("{"), em(), em()],
      [em(), kw("return"), fn("query"), pn("("), st("\"all\""), pn(")"), pn(";"), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("d"), op("="), fn("getData"), pn("("), pn(")"), pn(";"), em()],
      [fn("show"), pn("("), vr("d"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//name"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1)

  result.add DrillChallenge(id: 46,
    description: "Symbols in file", shortcut: "<leader>ss",
    hint: "Press Space s s to list symbols in current file", mnemonic: "Space s s = symbols in this file (smart)",
    scope: scopeFile, priority: priCritical, tier: tierLazyVim,
    grid: [
      [kw("struct"), ty("App"), pn("{"), em(), em(), em(), em(), em()],
      [em(), vr("name"), pn(":"), ty("Str"), pn(","), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [kw("impl"), ty("App"), pn("{"), em(), em(), em(), em(), em()],
      [em(), kw("fn"), fn("new"), pn("("), pn(")"), ty("App"), pn("{"), em()],
      [em(), em(), ty("App"), pn("{"), vr("name"), pn(":"), st("\"\""), pn("}")],
      [em(), pn("}"), em(), em(), em(), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 4, cursorCol: 2, targetRow: 0, targetCol: 1)

  result.add DrillChallenge(id: 47,
    description: "Symbols in workspace", shortcut: "<leader>sS",
    hint: "Press Space s S to search symbols across workspace", mnemonic: "Space s S = symbols in whole workspace (smart)",
    scope: scopeProject, priority: priCritical, tier: tierLazyVim,
    grid: [
      [cm("//a.rs"), kw("fn"), fn("serve"), pn("("), pn(")"), pn("{"), pn("}"), em()],
      [cm("//b.rs"), kw("fn"), fn("route"), pn("("), pn(")"), pn("{"), pn("}"), em()],
      [cm("//c.rs"), kw("fn"), fn("model"), pn("("), pn(")"), pn("{"), pn("}"), em()],
      [cm("//d.rs"), kw("fn"), fn("query"), pn("("), pn(")"), pn("{"), pn("}"), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//find"), cm("symbol"), cm("across"), cm("files"), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 2, targetRow: 2, targetCol: 2)

  result.add DrillChallenge(id: 48,
    description: "Change in quotes", shortcut: "ci\"",
    hint: "Press ci\" to replace text inside quotes", mnemonic: "change inside quotes",
    scope: scopeLine, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("let"), vr("msg"), op("="), st("\"old\""), pn(";"), em(), em(), em()],
      [fn("send"), pn("("), vr("msg"), pn(")"), pn(";"), em(), em(), em()],
      [fn("log"), pn("("), st("\"sent\""), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//chg"), cm("quote"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 3, targetRow: 0, targetCol: 3)

  result.add DrillChallenge(id: 49,
    description: "Delete around parens", shortcut: "da(",
    hint: "Press da( to delete parentheses and contents", mnemonic: "delete around parentheses",
    scope: scopeLine, priority: priMedium, tier: tierLazyVim,
    grid: [
      [kw("let"), vr("r"), op("="), fn("calc"), pn("("), vr("a"), op("+"), vr("b")],
      [pn(")"), pn(";"), em(), em(), em(), em(), em(), em()],
      [fn("print"), pn("("), vr("r"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("// rm"), cm("parens"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 5, targetRow: 0, targetCol: 4)

  result.add DrillChallenge(id: 50,
    description: "Yank inner word", shortcut: "yiw",
    hint: "Press yiw to copy the word under cursor", mnemonic: "yank inner word",
    scope: scopeLine, priority: priLow, tier: tierLazyVim,
    grid: [
      [kw("let"), vr("alpha"), op("="), nm("100"), pn(";"), em(), em(), em()],
      [kw("let"), vr("beta"), op("="), nm("200"), pn(";"), em(), em(), em()],
      [kw("let"), vr("gamma"), op("="), vr("alpha"), op("+"), vr("beta"), pn(";"), em()],
      [fn("print"), pn("("), vr("gamma"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//yank"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1)

  # === TIER 4: WORKFLOW MASTER ===

  result.add DrillChallenge(id: 51,
    description: "Window left", shortcut: "<C-h>",
    hint: "Press Ctrl+H to move to the left split window", mnemonic: "Ctrl+h = move to left split",
    scope: scopeFile, priority: priLow, tier: tierWorkflowMaster,
    grid: [
      [cm("//left"), pn("|"), cm("//rite"), em(), em(), em(), em(), em()],
      [kw("fn"), fn("a"), pn("|"), kw("fn"), fn("b"), em(), em(), em()],
      [em(), vr("x"), pn("|"), em(), vr("y"), em(), em(), em()],
      [pn("}"), em(), pn("|"), pn("}"), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [cm("//move"), cm("left"), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 1, cursorCol: 3, targetRow: 1, targetCol: 1)

  result.add DrillChallenge(id: 52,
    description: "Close buffer", shortcut: "<leader>bd",
    hint: "Press Space b d to close the current buffer", mnemonic: "Space b d = buffer delete",
    scope: scopeFile, priority: priLow, tier: tierWorkflowMaster,
    grid: [
      [cm("//buf1"), cm("buf2"), cm("buf3"), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("temp"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), cm("//close"), cm("this"), cm("buf"), em(), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    cursorRow: 2, cursorCol: 0, targetRow: 2, targetCol: 0)


# ── Procedural Drill Generation ──────────────────────────────────────────────

type
  MotionKind = enum
    mkNextWord, mkPrevWord, mkEndWord,          # w, b, e
    mkLineStart, mkLineEnd, mkFirstNonBlank,    # 0, $, ^
    mkFirstRow, mkLastRow,                       # gg, G
    mkNextPara, mkPrevPara,                      # }, {
    mkMatchBracket,                              # %
    mkFindChar, mkTillChar,                      # f, t
    mkHalfPageDown, mkHalfPageUp,               # C-d, C-u
    mkInPlace,                                   # K, V, dd, yy, gcc, etc.
    mkSearchForward, mkSearchBackward,           # /, ?, *, #, n, N
    mkJumpBack, mkJumpForward,                   # C-o, C-i
    mkLspJump,                                   # gd, gr
    mkCustom                                     # leader-prefixed

  ShortcutSemantics = object
    motion: MotionKind
    needsBrackets, needsBlankRow, needsMultipleWords: bool
    needsFunctions, needsStrings: bool

# Vocabulary pools for procedural grid generation
const
  procFuncNames = ["parse", "fetch", "render", "build", "init", "setup",
                   "handle", "process", "validate", "transform", "encode",
                   "decode", "load", "save", "open", "close", "read",
                   "write", "send", "recv"]
  procVarNames = ["data", "buf", "val", "res", "item", "node", "key",
                  "idx", "ptr", "ctx", "cfg", "err", "msg", "src",
                  "dst", "tmp", "out", "acc", "cnt", "len"]
  procTypeNames = ["int", "str", "bool", "f64", "Node", "Data",
                   "List", "Map", "Vec", "Opt", "Err", "Buf",
                   "Path", "File", "Cfg", "Req"]
  procKeywords = ["let", "const", "fn", "if", "else", "for", "while",
                  "ret", "use", "mod", "pub", "mut", "match", "type"]
  procStringLits = ["\"ok\"", "\"err\"", "\"hi\"", "\"no\"", "\"yes\"",
                    "\"nil\"", "\"\"", "\"x\"", "\"data\"", "\"cfg\""]
  procNumbers = ["0", "1", "42", "100", "255", "10", "7", "3", "99", "64"]

proc genFunctionDef(rng: var Rand): CellGrid =
  let fnName = procFuncNames[rng.rand(procFuncNames.high)]
  let param1 = procVarNames[rng.rand(procVarNames.high)]
  let param2 = procVarNames[rng.rand(procVarNames.high)]
  let retType = procTypeNames[rng.rand(procTypeNames.high)]
  let body1fn = procFuncNames[rng.rand(procFuncNames.high)]
  let body2fn = procFuncNames[rng.rand(procFuncNames.high)]
  let localVar = procVarNames[rng.rand(procVarNames.high)]
  let numLit = procNumbers[rng.rand(procNumbers.high)]
  result = [
    [kw("fn"), fn(fnName), pn("("), vr(param1), pn(","), vr(param2), pn(")"), ty(retType)],
    [em(), kw("let"), vr(localVar), op("="), fn(body1fn), pn("("), vr(param1), pn(")")],
    [em(), kw("if"), vr(localVar), op(">"), nm(numLit), pn("{"), em(), em()],
    [em(), em(), fn(body2fn), pn("("), vr(localVar), pn(")"), pn(";"), em()],
    [em(), pn("}"), em(), em(), em(), em(), em(), em()],
    [em(), kw("ret"), vr(localVar), pn(";"), em(), em(), em(), em()],
    [pn("}"), em(), em(), em(), em(), em(), em(), em()],
    [em(), em(), em(), em(), em(), em(), em(), em()]
  ]

proc genIfElseBlock(rng: var Rand): CellGrid =
  let v1 = procVarNames[rng.rand(procVarNames.high)]
  let v2 = procVarNames[rng.rand(procVarNames.high)]
  let fn1 = procFuncNames[rng.rand(procFuncNames.high)]
  let fn2 = procFuncNames[rng.rand(procFuncNames.high)]
  let fn3 = procFuncNames[rng.rand(procFuncNames.high)]
  let num1 = procNumbers[rng.rand(procNumbers.high)]
  let str1 = procStringLits[rng.rand(procStringLits.high)]
  result = [
    [kw("let"), vr(v1), op("="), fn(fn1), pn("("), pn(")"), pn(";"), em()],
    [kw("let"), vr(v2), op("="), nm(num1), pn(";"), em(), em(), em()],
    [kw("if"), vr(v1), op(">"), vr(v2), pn("{"), em(), em(), em()],
    [em(), fn(fn2), pn("("), st(str1), pn(")"), pn(";"), em(), em()],
    [pn("}"), kw("else"), pn("{"), em(), em(), em(), em(), em()],
    [em(), fn(fn3), pn("("), vr(v1), pn(","), vr(v2), pn(")"), pn(";")],
    [pn("}"), em(), em(), em(), em(), em(), em(), em()],
    [em(), em(), em(), em(), em(), em(), em(), em()]
  ]

proc genForLoop(rng: var Rand): CellGrid =
  let iterVar = procVarNames[rng.rand(procVarNames.high)]
  let collection = procVarNames[rng.rand(procVarNames.high)]
  let fn1 = procFuncNames[rng.rand(procFuncNames.high)]
  let fn2 = procFuncNames[rng.rand(procFuncNames.high)]
  let acc = procVarNames[rng.rand(procVarNames.high)]
  result = [
    [kw("let"), kw("mut"), vr(acc), op("="), nm("0"), pn(";"), em(), em()],
    [kw("for"), vr(iterVar), kw("in"), vr(collection), pn("{"), em(), em(), em()],
    [em(), vr(acc), op("+="), fn(fn1), pn("("), vr(iterVar), pn(")"), pn(";")],
    [em(), kw("if"), vr(acc), op(">"), nm("100"), pn("{"), em(), em()],
    [em(), em(), kw("ret"), vr(acc), pn(";"), em(), em(), em()],
    [em(), pn("}"), em(), em(), em(), em(), em(), em()],
    [pn("}"), em(), em(), em(), em(), em(), em(), em()],
    [fn(fn2), pn("("), vr(acc), pn(")"), pn(";"), em(), em(), em()]
  ]

proc genImportsAndDefs(rng: var Rand): CellGrid =
  let mod1 = procFuncNames[rng.rand(procFuncNames.high)]
  let mod2 = procFuncNames[rng.rand(procFuncNames.high)]
  let v1 = procVarNames[rng.rand(procVarNames.high)]
  let v2 = procVarNames[rng.rand(procVarNames.high)]
  let fn1 = procFuncNames[rng.rand(procFuncNames.high)]
  let t1 = procTypeNames[rng.rand(procTypeNames.high)]
  let num1 = procNumbers[rng.rand(procNumbers.high)]
  result = [
    [kw("use"), st(mod1), pn(";"), em(), em(), em(), em(), em()],
    [kw("use"), st(mod2), pn(";"), em(), em(), em(), em(), em()],
    [em(), em(), em(), em(), em(), em(), em(), em()],
    [kw("const"), vr(v1), pn(":"), ty(t1), op("="), nm(num1), pn(";"), em()],
    [kw("let"), vr(v2), op("="), fn(fn1), pn("("), vr(v1), pn(")"), pn(";")],
    [em(), em(), em(), em(), em(), em(), em(), em()],
    [cm("// " & mod1), em(), em(), em(), em(), em(), em(), em()],
    [em(), em(), em(), em(), em(), em(), em(), em()]
  ]

proc genStructDef(rng: var Rand): CellGrid =
  let typeName = procTypeNames[rng.rand(procTypeNames.high)]
  let f1 = procVarNames[rng.rand(procVarNames.high)]
  let f2 = procVarNames[rng.rand(procVarNames.high)]
  let f3 = procVarNames[rng.rand(procVarNames.high)]
  let t1 = procTypeNames[rng.rand(procTypeNames.high)]
  let t2 = procTypeNames[rng.rand(procTypeNames.high)]
  let t3 = procTypeNames[rng.rand(procTypeNames.high)]
  result = [
    [kw("type"), ty(typeName), pn("{"), em(), em(), em(), em(), em()],
    [em(), vr(f1), pn(":"), ty(t1), pn(","), em(), em(), em()],
    [em(), vr(f2), pn(":"), ty(t2), pn(","), em(), em(), em()],
    [em(), vr(f3), pn(":"), ty(t3), pn(","), em(), em(), em()],
    [pn("}"), em(), em(), em(), em(), em(), em(), em()],
    [em(), em(), em(), em(), em(), em(), em(), em()],
    [kw("let"), vr("x"), op("="), ty(typeName), pn("{"), vr(f1), pn(":"), nm("0")],
    [pn("}"), pn(";"), em(), em(), em(), em(), em(), em()]
  ]

proc genRandomGrid(rng: var Rand): CellGrid =
  let choice = rng.rand(4)
  case choice
  of 0: return genFunctionDef(rng)
  of 1: return genIfElseBlock(rng)
  of 2: return genForLoop(rng)
  of 3: return genImportsAndDefs(rng)
  of 4: return genStructDef(rng)
  else: return genFunctionDef(rng)

proc findNonEmptyCell(grid: CellGrid, rng: var Rand, avoidR, avoidC: int): (int, int) =
  ## Find a random non-empty cell, avoiding the given position
  var candidates: seq[(int, int)] = @[]
  for r in 0..<GridRows:
    for c in 0..<GridCols:
      if grid[r][c].text.len > 0 and not (r == avoidR and c == avoidC):
        candidates.add (r, c)
  if candidates.len > 0:
    return candidates[rng.rand(candidates.high)]
  return (0, 0)

proc findNextWord(grid: CellGrid, r, c: int): (int, int) =
  ## Find the next non-empty cell after (r,c) reading left-to-right, top-to-bottom
  var col = c + 1
  var row = r
  while row < GridRows:
    while col < GridCols:
      if grid[row][col].text.len > 0:
        return (row, col)
      col += 1
    row += 1
    col = 0
  return (r, c)  # fallback: no next word

proc findPrevWord(grid: CellGrid, r, c: int): (int, int) =
  ## Find the previous non-empty cell before (r,c)
  var col = c - 1
  var row = r
  while row >= 0:
    while col >= 0:
      if grid[row][col].text.len > 0:
        return (row, col)
      col -= 1
    row -= 1
    col = GridCols - 1
  return (r, c)

proc findFirstNonEmpty(grid: CellGrid, row: int): int =
  for c in 0..<GridCols:
    if grid[row][c].text.len > 0:
      return c
  return 0

proc findLastNonEmpty(grid: CellGrid, row: int): int =
  for c in countdown(GridCols - 1, 0):
    if grid[row][c].text.len > 0:
      return c
  return 0

proc computeTarget(grid: CellGrid, cursorR, cursorC: int, motion: MotionKind): (int, int) =
  case motion
  of mkNextWord: return findNextWord(grid, cursorR, cursorC)
  of mkPrevWord: return findPrevWord(grid, cursorR, cursorC)
  of mkEndWord: return (cursorR, findLastNonEmpty(grid, cursorR))
  of mkLineStart: return (cursorR, 0)
  of mkLineEnd: return (cursorR, findLastNonEmpty(grid, cursorR))
  of mkFirstNonBlank: return (cursorR, findFirstNonEmpty(grid, cursorR))
  of mkFirstRow: return (0, findFirstNonEmpty(grid, 0))
  of mkLastRow:
    for r in countdown(GridRows - 1, 0):
      if grid[r][0].text.len > 0 or findFirstNonEmpty(grid, r) > 0:
        return (r, findFirstNonEmpty(grid, r))
    return (GridRows - 1, 0)
  of mkNextPara:
    var r = cursorR + 1
    # Skip non-blank lines
    while r < GridRows and (grid[r][0].text.len > 0 or findFirstNonEmpty(grid, r) > 0):
      r += 1
    # Skip blank lines
    while r < GridRows and grid[r][0].text.len == 0 and findFirstNonEmpty(grid, r) == 0:
      r += 1
    if r >= GridRows: r = GridRows - 1
    return (r, findFirstNonEmpty(grid, r))
  of mkPrevPara:
    var r = cursorR - 1
    while r > 0 and (grid[r][0].text.len > 0 or findFirstNonEmpty(grid, r) > 0):
      r -= 1
    while r > 0 and grid[r][0].text.len == 0 and findFirstNonEmpty(grid, r) == 0:
      r -= 1
    if r < 0: r = 0
    return (r, findFirstNonEmpty(grid, r))
  of mkHalfPageDown:
    let target = min(cursorR + 4, GridRows - 1)
    return (target, cursorC)
  of mkHalfPageUp:
    let target = max(cursorR - 4, 0)
    return (target, cursorC)
  of mkInPlace: return (cursorR, cursorC)
  of mkMatchBracket, mkFindChar, mkTillChar, mkSearchForward, mkSearchBackward,
     mkJumpBack, mkJumpForward, mkLspJump, mkCustom:
    return (cursorR, cursorC)  # these need context we don't simulate

proc shortcutMotion(shortcut: string): MotionKind =
  case shortcut
  of "w": mkNextWord
  of "b": mkPrevWord
  of "e": mkEndWord
  of "0": mkLineStart
  of "$": mkLineEnd
  of "^": mkFirstNonBlank
  of "gg": mkFirstRow
  of "G": mkLastRow
  of "}": mkNextPara
  of "{": mkPrevPara
  of "%": mkMatchBracket
  of "<C-d>": mkHalfPageDown
  of "<C-u>": mkHalfPageUp
  of "dd", "yy", "p", "u", "V", "gcc", "gbc", "K", "ciw", "<leader>ca",
     "<leader>cr", "<leader>e", "<leader>ff", "<leader>sg", "<leader>ss",
     "<leader>sS", "<leader>bd", "]d", "zo", "zc", "za":
    mkInPlace
  of "f": mkFindChar
  of "t": mkTillChar
  of "/", "?": mkSearchForward
  of "*": mkSearchForward
  of "#": mkSearchBackward
  of "n": mkSearchForward
  of "N": mkSearchBackward
  of "<C-o>": mkJumpBack
  of "<C-i>": mkJumpForward
  of "gd", "gr": mkLspJump
  else: mkCustom

proc isValidProceduralDrill(grid: CellGrid, cursorR, cursorC, targetR, targetC: int, motion: MotionKind): bool =
  # Bounds check
  if cursorR < 0 or cursorR >= GridRows or cursorC < 0 or cursorC >= GridCols: return false
  if targetR < 0 or targetR >= GridRows or targetC < 0 or targetC >= GridCols: return false
  # For movement motions, cursor must differ from target
  if motion != mkInPlace and cursorR == targetR and cursorC == targetC: return false
  # Grid should have content at cursor position for movement motions
  if motion != mkInPlace and grid[cursorR][cursorC].text.len == 0: return false
  return true

proc generateProceduralDrill(rng: var Rand, drill: DrillChallenge): DrillChallenge =
  ## Generate a variant of an existing drill with a fresh random grid
  let motion = shortcutMotion(drill.shortcut)
  var bestGrid: CellGrid
  var bestCR, bestCC, bestTR, bestTC: int

  for attempt in 0..9:
    let grid = genRandomGrid(rng)

    # Place cursor at a sensible position
    var cursorR, cursorC: int
    case motion
    of mkNextWord, mkEndWord, mkLineEnd:
      # Start somewhere in first half
      cursorR = rng.rand(3)
      cursorC = rng.rand(2)
      # Find a non-empty cell near there
      for c in cursorC..<GridCols:
        if grid[cursorR][c].text.len > 0:
          cursorC = c
          break
    of mkPrevWord, mkLineStart, mkFirstNonBlank:
      # Start somewhere past the beginning
      cursorR = rng.rand(1..4)
      cursorC = rng.rand(2..min(5, GridCols - 1))
      for c in countdown(cursorC, 0):
        if grid[cursorR][c].text.len > 0:
          cursorC = c
          break
    of mkFirstRow:
      cursorR = rng.rand(3..6)
      cursorC = findFirstNonEmpty(grid, cursorR)
    of mkLastRow:
      cursorR = rng.rand(0..2)
      cursorC = findFirstNonEmpty(grid, cursorR)
    of mkNextPara, mkHalfPageDown:
      cursorR = rng.rand(0..2)
      cursorC = findFirstNonEmpty(grid, cursorR)
    of mkPrevPara, mkHalfPageUp:
      cursorR = rng.rand(4..6)
      cursorC = findFirstNonEmpty(grid, cursorR)
    of mkInPlace:
      let (r, c) = findNonEmptyCell(grid, rng, -1, -1)
      cursorR = r
      cursorC = c
    else:
      let (r, c) = findNonEmptyCell(grid, rng, -1, -1)
      cursorR = r
      cursorC = c

    let (targetR, targetC) = computeTarget(grid, cursorR, cursorC, motion)

    if isValidProceduralDrill(grid, cursorR, cursorC, targetR, targetC, motion):
      bestGrid = grid
      bestCR = cursorR
      bestCC = cursorC
      bestTR = targetR
      bestTC = targetC
      return DrillChallenge(
        id: drill.id,
        description: drill.description,
        shortcut: drill.shortcut,
        hint: drill.hint,
        mnemonic: drill.mnemonic,
        grid: bestGrid,
        cursorRow: bestCR, cursorCol: bestCC,
        targetRow: bestTR, targetCol: bestTC,
        scope: drill.scope,
        priority: drill.priority,
        tier: drill.tier)

  # Fallback: return original drill unchanged
  return drill

proc maybeGenerateVariant(rng: var Rand, drill: DrillChallenge, stats: ShortcutStats): DrillChallenge =
  ## After 3+ attempts on a drill, 50% chance to swap in a procedural variant
  let motion = shortcutMotion(drill.shortcut)
  # Only generate variants for motions we can simulate
  if motion in {mkCustom, mkFindChar, mkTillChar, mkMatchBracket,
                mkSearchForward, mkSearchBackward, mkJumpBack, mkJumpForward, mkLspJump}:
    return drill
  if stats.totalAttempts >= 3 and rng.rand(1.0) < 0.5:
    return generateProceduralDrill(rng, drill)
  return drill

proc initWorkflows(): seq[WorkflowScenario] =
  result = @[]

  result.add WorkflowScenario(
    name: "Debug: Jump & Return",
    description: "Jump to definition, then return to where you were",
    grid: [
      [kw("fn"), fn("add"), pn("("), vr("a"), pn(","), vr("b"), pn(")"), pn("{")],
      [em(), kw("ret"), vr("a"), op("+"), vr("b"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("r"), op("="), fn("add"), pn("("), nm("3"), pn(","), nm("4")],
      [fn("log"), pn("("), vr("r"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Jump to the definition of add()", shortcut: "gd",
        cursorRow: 4, cursorCol: 3, targetRow: 0, targetCol: 1),
      WorkflowStep(instruction: "Go back to where you were", shortcut: "<C-o>",
        cursorRow: 0, cursorCol: 1, targetRow: 4, targetCol: 3)
    ])

  result.add WorkflowScenario(
    name: "Search Cycle",
    description: "Search for a word under cursor, then cycle through matches",
    grid: [
      [kw("let"), vr("count"), op("="), nm("0"), pn(";"), em(), em(), em()],
      [kw("for"), pn("("), vr("i"), op("in"), vr("items"), pn(")"), pn("{"), em()],
      [em(), vr("count"), op("+="), vr("i"), pn("."), fn("len"), pn(";"), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [fn("print"), pn("("), vr("count"), pn(")"), pn(";"), em(), em(), em()],
      [kw("if"), vr("count"), op(">"), nm("10"), pn("{"), em(), em(), em()],
      [em(), fn("reset"), pn("("), vr("count"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Search for the word under cursor (count)", shortcut: "*",
        cursorRow: 0, cursorCol: 1, targetRow: 2, targetCol: 1),
      WorkflowStep(instruction: "Jump to the next match", shortcut: "n",
        cursorRow: 2, cursorCol: 1, targetRow: 4, targetCol: 2),
      WorkflowStep(instruction: "Jump to the previous match", shortcut: "N",
        cursorRow: 4, cursorCol: 2, targetRow: 2, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "Refactor Rename",
    description: "Go to definition of a symbol, then rename it across the project",
    grid: [
      [kw("fn"), fn("calc"), pn("("), vr("x"), pn(":"), ty("int"), pn(")"), pn("{")],
      [em(), kw("ret"), vr("x"), op("*"), nm("2"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("val"), op("="), fn("calc"), pn("("), nm("5"), pn(")"), pn(";")],
      [kw("let"), vr("out"), op("="), fn("calc"), pn("("), vr("val"), pn(")"), pn(";")],
      [fn("print"), pn("("), vr("out"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Jump to the definition of calc()", shortcut: "gd",
        cursorRow: 4, cursorCol: 3, targetRow: 0, targetCol: 1),
      WorkflowStep(instruction: "Rename the symbol under cursor", shortcut: "<leader>cr",
        cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "Code Review: Fold Overview",
    description: "Fold all code, navigate folds, then open one to inspect",
    grid: [
      [kw("fn"), fn("init"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("setup"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("run"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("cfg"), op("="), fn("load"), pn("("), pn(")"), pn(";")],
      [em(), fn("exec"), pn("("), vr("cfg"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [cm("//end"), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Fold all code blocks", shortcut: "zM",
        cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 0),
      WorkflowStep(instruction: "Navigate down to the next fold", shortcut: "j",
        cursorRow: 0, cursorCol: 0, targetRow: 3, targetCol: 0),
      WorkflowStep(instruction: "Open the fold under cursor", shortcut: "zo",
        cursorRow: 3, cursorCol: 0, targetRow: 3, targetCol: 0)
    ])

  result.add WorkflowScenario(
    name: "LSP Full Flow",
    description: "Full LSP workflow: definition, docs, back, then references",
    grid: [
      [kw("fn"), fn("parse"), pn("("), vr("s"), pn(":"), ty("str"), pn(")"), ty("Node")],
      [em(), kw("let"), vr("tok"), op("="), fn("lex"), pn("("), vr("s"), pn(")")],
      [em(), kw("ret"), fn("build"), pn("("), vr("tok"), pn(")"), pn(";"), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [kw("let"), vr("ast"), op("="), fn("parse"), pn("("), st("\"hi\""), pn(")"), pn(";")],
      [kw("let"), vr("out"), op("="), fn("eval"), pn("("), vr("ast"), pn(")"), pn(";")],
      [fn("dump"), pn("("), fn("parse"), pn("("), vr("out"), pn(")"), pn(")"), pn(";")],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Jump to the definition of parse()", shortcut: "gd",
        cursorRow: 4, cursorCol: 3, targetRow: 0, targetCol: 1),
      WorkflowStep(instruction: "Show hover documentation for parse", shortcut: "K",
        cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1),
      WorkflowStep(instruction: "Go back to the call site", shortcut: "<C-o>",
        cursorRow: 0, cursorCol: 1, targetRow: 4, targetCol: 3),
      WorkflowStep(instruction: "Find all references to parse()", shortcut: "gr",
        cursorRow: 4, cursorCol: 3, targetRow: 6, targetCol: 2)
    ])

  result.add WorkflowScenario(
    name: "Quick Fix",
    description: "Jump to the next diagnostic error and apply a code action",
    grid: [
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("x"), op("="), nm("10"), pn(";"), em(), em()],
      [em(), kw("let"), vr("y"), op("="), vr("x"), op("/"), nm("0"), pn(";")],
      [em(), fn("print"), pn("("), vr("y"), pn(")"), pn(";"), em(), em()],
      [em(), kw("let"), vr("z"), pn(":"), ty("str"), op("="), nm("42"), pn(";")],
      [em(), fn("print"), pn("("), vr("z"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Jump to the next diagnostic", shortcut: "]d",
        cursorRow: 0, cursorCol: 0, targetRow: 2, targetCol: 6),
      WorkflowStep(instruction: "Open code actions to fix the error", shortcut: "<leader>ca",
        cursorRow: 2, cursorCol: 6, targetRow: 2, targetCol: 6)
    ])

  result.add WorkflowScenario(
    name: "Find and Edit",
    description: "Search for a term, then change the word under cursor",
    grid: [
      [kw("const"), vr("MAX"), op("="), nm("100"), pn(";"), em(), em(), em()],
      [kw("const"), vr("MIN"), op("="), nm("0"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("clamp"), pn("("), vr("v"), pn(")"), pn("{"), em(), em()],
      [em(), kw("if"), vr("v"), op(">"), vr("MAX"), kw("ret"), vr("MAX"), pn(";")],
      [em(), kw("if"), vr("v"), op("<"), vr("MIN"), kw("ret"), vr("MIN"), pn(";")],
      [em(), kw("ret"), vr("v"), pn(";"), em(), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Search for 'MAX' in the file", shortcut: "/",
        cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 1),
      WorkflowStep(instruction: "Change the word under cursor", shortcut: "ciw",
        cursorRow: 0, cursorCol: 1, targetRow: 0, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "File Navigation",
    description: "Find a file by name, then toggle the file explorer",
    grid: [
      [cm("//src"), em(), em(), em(), em(), em(), em(), em()],
      [pn("|"), st("main"), pn("."), st("rs"), em(), em(), em(), em()],
      [pn("|"), st("lib"), pn("."), st("rs"), em(), em(), em(), em()],
      [pn("|"), st("util"), pn("."), st("rs"), em(), em(), em(), em()],
      [cm("//test"), em(), em(), em(), em(), em(), em(), em()],
      [pn("|"), st("test"), pn("."), st("rs"), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Open the file finder", shortcut: "<leader>ff",
        cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 0),
      WorkflowStep(instruction: "Toggle the file explorer sidebar", shortcut: "<leader>e",
        cursorRow: 0, cursorCol: 0, targetRow: 0, targetCol: 0)
    ])

  result.add WorkflowScenario(
    name: "Comment Block",
    description: "Select lines visually, then toggle line comments",
    grid: [
      [kw("fn"), fn("setup"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), fn("log"), pn("("), st("\"a\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("log"), pn("("), st("\"b\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("log"), pn("("), st("\"c\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("init"), pn("("), pn(")"), pn(";"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Enter visual line mode to select lines", shortcut: "V",
        cursorRow: 1, cursorCol: 1, targetRow: 3, targetCol: 1),
      WorkflowStep(instruction: "Toggle comment on selected lines", shortcut: "gcc",
        cursorRow: 1, cursorCol: 1, targetRow: 3, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "Copy and Paste",
    description: "Yank a line, then paste it below",
    grid: [
      [kw("use"), st("std"), pn("::"), st("io"), pn(";"), em(), em(), em()],
      [kw("use"), st("std"), pn("::"), st("fs"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("f"), op("="), fn("open"), pn("("), st("\"x\""), pn(")")],
      [em(), fn("read"), pn("("), vr("f"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Yank (copy) the current line", shortcut: "yy",
        cursorRow: 4, cursorCol: 1, targetRow: 4, targetCol: 1),
      WorkflowStep(instruction: "Paste the yanked line below", shortcut: "p",
        cursorRow: 4, cursorCol: 1, targetRow: 5, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "Delete and Undo",
    description: "Delete a line, then undo to bring it back",
    grid: [
      [kw("fn"), fn("process"), pn("("), vr("d"), pn(":"), ty("Data"), pn(")"), pn("{")],
      [em(), fn("validate"), pn("("), vr("d"), pn(")"), pn(";"), em(), em()],
      [em(), fn("debug"), pn("("), st("\"rm\""), pn(")"), pn(";"), em(), em()],
      [em(), fn("transform"), pn("("), vr("d"), pn(")"), pn(";"), em(), em()],
      [em(), fn("save"), pn("("), vr("d"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Delete the debug line", shortcut: "dd",
        cursorRow: 2, cursorCol: 1, targetRow: 2, targetCol: 1),
      WorkflowStep(instruction: "Undo the deletion", shortcut: "u",
        cursorRow: 2, cursorCol: 1, targetRow: 2, targetCol: 1)
    ])

  result.add WorkflowScenario(
    name: "Search Replace",
    description: "Find a word, jump to next match, then change it in place",
    grid: [
      [kw("let"), vr("temp"), op("="), fn("get"), pn("("), pn(")"), pn(";"), em()],
      [kw("if"), vr("temp"), op(">"), nm("100"), pn("{"), em(), em(), em()],
      [em(), fn("warn"), pn("("), vr("temp"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [fn("log"), pn("("), st("\"t:\""), pn(","), vr("temp"), pn(")"), pn(";"), em()],
      [fn("store"), pn("("), vr("temp"), pn(")"), pn(";"), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Search for the word under cursor (temp)", shortcut: "*",
        cursorRow: 0, cursorCol: 1, targetRow: 1, targetCol: 1),
      WorkflowStep(instruction: "Jump to the next occurrence", shortcut: "n",
        cursorRow: 1, cursorCol: 1, targetRow: 2, targetCol: 3),
      WorkflowStep(instruction: "Change the word to a new name", shortcut: "ciw",
        cursorRow: 2, cursorCol: 3, targetRow: 2, targetCol: 3)
    ])

  result.add WorkflowScenario(
    name: "Window Split Flow",
    description: "Split the window horizontally, then move to the bottom pane",
    grid: [
      [cm("//top"), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("render"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("el"), op("="), fn("query"), pn("("), st("\"#a\""), pn(")")],
      [em(), fn("draw"), pn("("), vr("el"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [cm("//bot"), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("style"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Split window horizontally", shortcut: "<C-w>s",
        cursorRow: 1, cursorCol: 0, targetRow: 1, targetCol: 0),
      WorkflowStep(instruction: "Move to the bottom window", shortcut: "<C-j>",
        cursorRow: 1, cursorCol: 0, targetRow: 6, targetCol: 0)
    ])

  result.add WorkflowScenario(
    name: "Diagnostic Sweep",
    description: "Walk through multiple diagnostics and fix the last one",
    grid: [
      [kw("fn"), fn("load"), pn("("), vr("p"), pn(":"), ty("Path"), pn(")"), pn("{")],
      [em(), kw("let"), vr("f"), op("="), fn("open"), pn("("), vr("p"), pn(")")],
      [em(), kw("let"), vr("d"), pn(":"), ty("int"), op("="), st("\"no\""), pn(";")],
      [em(), kw("let"), vr("x"), op("="), vr("d"), op("/"), nm("0"), pn(";")],
      [em(), fn("write"), pn("("), vr("x"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Jump to the first diagnostic", shortcut: "]d",
        cursorRow: 0, cursorCol: 0, targetRow: 2, targetCol: 7),
      WorkflowStep(instruction: "Jump to the next diagnostic", shortcut: "]d",
        cursorRow: 2, cursorCol: 7, targetRow: 3, targetCol: 6),
      WorkflowStep(instruction: "Apply a code action to fix it", shortcut: "<leader>ca",
        cursorRow: 3, cursorCol: 6, targetRow: 3, targetCol: 6)
    ])

  result.add WorkflowScenario(
    name: "Grep and Jump",
    description: "Search the entire project with grep, then jump to definition",
    grid: [
      [kw("mod"), st("auth"), pn(";"), em(), em(), em(), em(), em()],
      [kw("mod"), st("db"), pn(";"), em(), em(), em(), em(), em()],
      [em(), em(), em(), em(), em(), em(), em(), em()],
      [kw("fn"), fn("main"), pn("("), pn(")"), pn("{"), em(), em(), em()],
      [em(), kw("let"), vr("usr"), op("="), fn("login"), pn("("), pn(")"), pn(";")],
      [em(), kw("let"), vr("row"), op("="), fn("fetch"), pn("("), vr("usr"), pn(")")],
      [em(), fn("render"), pn("("), vr("row"), pn(")"), pn(";"), em(), em()],
      [pn("}"), em(), em(), em(), em(), em(), em(), em()]
    ],
    steps: @[
      WorkflowStep(instruction: "Search the project with live grep", shortcut: "<leader>sg",
        cursorRow: 4, cursorCol: 4, targetRow: 4, targetCol: 4),
      WorkflowStep(instruction: "Jump to the definition of login()", shortcut: "gd",
        cursorRow: 4, cursorCol: 4, targetRow: 0, targetCol: 1)
    ])


proc initPairQuestions(): seq[PairQuestion] =
  result = @[]

  result.add PairQuestion(id: 0,
    scenario: "Cursor on parseConfig(). Jump to where it's DEFINED.",
    choiceA: "gd", choiceB: "gr", correctChoice: 'A',
    explanationA: "gd = Go to Definition — jumps to where the function is built",
    explanationB: "gr = Go to References — shows all places that USE it",
    mnemonic: "d = definition (where it's DECLARED)",
    pairGroup: "gd/gr")

  result.add PairQuestion(id: 1,
    scenario: "Cursor on fetchUser(). See all places that CALL it.",
    choiceA: "gr", choiceB: "gd", correctChoice: 'A',
    explanationA: "gr = Go to References — lists every file/line that uses this symbol",
    explanationB: "gd = Go to Definition — jumps to where fetchUser is implemented",
    mnemonic: "r = references (who is REACHING for this function?)",
    pairGroup: "gd/gr")

  result.add PairQuestion(id: 2,
    scenario: "You want to read the implementation of validate().",
    choiceA: "gr", choiceB: "gd", correctChoice: 'B',
    explanationA: "gr = Go to References — shows callers, not the implementation itself",
    explanationB: "gd = Go to Definition — takes you straight to the source code body",
    mnemonic: "d = definition = the actual code DEFINITION you want to read",
    pairGroup: "gd/gr")

  result.add PairQuestion(id: 3,
    scenario: "Find every file that references the Config type.",
    choiceA: "gd", choiceB: "gr", correctChoice: 'B',
    explanationA: "gd = Go to Definition — jumps to one place: where Config is defined",
    explanationB: "gr = Go to References — lists ALL usages of Config across the project",
    mnemonic: "r = references = ROUND UP every mention",
    pairGroup: "gd/gr")

  result.add PairQuestion(id: 4,
    scenario: "You just used gd to jump to a definition. Go BACK.",
    choiceA: "Ctrl+o", choiceB: "Ctrl+i", correctChoice: 'A',
    explanationA: "Ctrl+o = jump to OLDER position — goes backward in the jump list",
    explanationB: "Ctrl+i = jump to newer position — goes forward in the jump list",
    mnemonic: "o = OLDER = go BACK to where you were before",
    pairGroup: "Ctrl+o/Ctrl+i")

  result.add PairQuestion(id: 5,
    scenario: "You pressed Ctrl+o too many times. Go FORWARD.",
    choiceA: "Ctrl+o", choiceB: "Ctrl+i", correctChoice: 'B',
    explanationA: "Ctrl+o = keeps going BACKWARD even further in history",
    explanationB: "Ctrl+i = jump forward (Inner/In) — reverses the Ctrl+o steps",
    mnemonic: "i = IN = step back IN to where you just were (forward)",
    pairGroup: "Ctrl+o/Ctrl+i")

  result.add PairQuestion(id: 6,
    scenario: "Return to the OLDER position in jump history.",
    choiceA: "Ctrl+i", choiceB: "Ctrl+o", correctChoice: 'B',
    explanationA: "Ctrl+i = goes forward to NEWER positions, not older",
    explanationB: "Ctrl+o = jumps to the OLDER position in the jump list",
    mnemonic: "o = OLDER — the letter o looks OLD and round like a history clock",
    pairGroup: "Ctrl+o/Ctrl+i")

  result.add PairQuestion(id: 7,
    scenario: "Undo your last Ctrl+o and move forward again.",
    choiceA: "Ctrl+i", choiceB: "Ctrl+o", correctChoice: 'A',
    explanationA: "Ctrl+i = move forward in jump list — undoes Ctrl+o",
    explanationB: "Ctrl+o = would go even further BACK, the opposite of what you want",
    mnemonic: "i comes after o in the alphabet — it moves you forward",
    pairGroup: "Ctrl+o/Ctrl+i")

  result.add PairQuestion(id: 8,
    scenario: "Search for the word under cursor FORWARD in file.",
    choiceA: "*", choiceB: "#", correctChoice: 'A',
    explanationA: "* = search forward for the word under cursor",
    explanationB: "# = search backward for the word under cursor",
    mnemonic: "* is a STAR shining ahead — it searches FORWARD",
    pairGroup: "*/#")

  result.add PairQuestion(id: 9,
    scenario: "Search for the word under cursor BACKWARD in file.",
    choiceA: "#", choiceB: "*", correctChoice: 'A',
    explanationA: "# = search backward — scans upward through the file",
    explanationB: "* = search forward — scans downward through the file",
    mnemonic: "# looks like a fence BEHIND you — it searches BACKWARD",
    pairGroup: "*/#")

  result.add PairQuestion(id: 10,
    scenario: "After pressing f), repeat the search in the SAME direction.",
    choiceA: ";", choiceB: ",", correctChoice: 'A',
    explanationA: "; = repeat the last f/t motion in the SAME direction",
    explanationB: ", = repeat the last f/t motion in the REVERSE direction",
    mnemonic: "; = SAME — semicolons continue the sentence in the same direction",
    pairGroup: ";/,")

  result.add PairQuestion(id: 11,
    scenario: "After pressing f), go back in the REVERSE direction.",
    choiceA: ",", choiceB: ";", correctChoice: 'A',
    explanationA: ", = repeat the last f/t motion in REVERSE — goes back",
    explanationB: "; = repeat the last f/t motion in the SAME direction — goes forward",
    mnemonic: ", = comma is a PAUSE, turns you around to go REVERSE",
    pairGroup: ";/,")

  result.add PairQuestion(id: 12,
    scenario: "Find function definitions in the CURRENT file only.",
    choiceA: "<leader>ss", choiceB: "<leader>sg", correctChoice: 'A',
    explanationA: "<leader>ss = search Symbols in current file (LSP-aware, smart)",
    explanationB: "<leader>sg = Grep across the whole project (raw text search)",
    mnemonic: "ss = Symbols in this Single file",
    pairGroup: "ss/sS/sg")

  result.add PairQuestion(id: 13,
    scenario: "Search for ANY text (comments, strings, code) across project.",
    choiceA: "<leader>ss", choiceB: "<leader>sg", correctChoice: 'B',
    explanationA: "<leader>ss = only searches symbols in the current file, not project-wide text",
    explanationB: "<leader>sg = Grep the whole project for any raw text match",
    mnemonic: "sg = Search by Grep — grep finds ANY text everywhere",
    pairGroup: "ss/sS/sg")

  result.add PairQuestion(id: 14,
    scenario: "Find class/function definitions across the WHOLE workspace.",
    choiceA: "<leader>sS", choiceB: "<leader>sg", correctChoice: 'A',
    explanationA: "<leader>sS = search Symbols in the whole workspace (LSP-aware, capital S = bigger scope)",
    explanationB: "<leader>sg = Grep for raw text, not LSP-aware symbol search",
    mnemonic: "sS = capital S means SUPER scope — symbols across all files",
    pairGroup: "ss/sS/sg")

  result.add PairQuestion(id: 15,
    scenario: "Grep for the string 'TODO' in all project files.",
    choiceA: "<leader>sS", choiceB: "<leader>sg", correctChoice: 'B',
    explanationA: "<leader>sS = searches LSP symbols, not raw text like TODO in comments",
    explanationB: "<leader>sg = Grep for any raw string across the entire project",
    mnemonic: "sg = Search Grep — grep is the tool for finding raw strings like TODO",
    pairGroup: "ss/sS/sg")

  result.add PairQuestion(id: 16,
    scenario: "Find all symbols in current file (smart, LSP-aware).",
    choiceA: "<leader>sg", choiceB: "<leader>ss", correctChoice: 'B',
    explanationA: "<leader>sg = Grep is raw text search, not smart/LSP-aware",
    explanationB: "<leader>ss = Symbols in current file, powered by LSP (smart and structured)",
    mnemonic: "ss = Smart Symbols in this Single file",
    pairGroup: "ss/sS/sg")

  result.add PairQuestion(id: 17,
    scenario: "After /search, go to the NEXT match forward.",
    choiceA: "n", choiceB: "N", correctChoice: 'A',
    explanationA: "n = next match — continues in the SAME direction as the original search",
    explanationB: "N = next match in REVERSE — goes backward against the search direction",
    mnemonic: "lowercase n = next = natural forward direction",
    pairGroup: "n/N")

  result.add PairQuestion(id: 18,
    scenario: "After /search, go to the PREVIOUS match backward.",
    choiceA: "N", choiceB: "n", correctChoice: 'A',
    explanationA: "N = search in REVERSE direction — goes to previous match",
    explanationB: "n = search in SAME direction — goes to next match forward",
    mnemonic: "capital N = No, go the other way! (REVERSE)",
    pairGroup: "n/N")

  result.add PairQuestion(id: 19,
    scenario: "Comment out a single line with a line comment (//).",
    choiceA: "gcc", choiceB: "gbc", correctChoice: 'A',
    explanationA: "gcc = toggle line Comment on current line (// style)",
    explanationB: "gbc = toggle Block Comment on current line (/* */ style)",
    mnemonic: "gcc = Go Comment Current line — c for line Comment (//)",
    pairGroup: "gcc/gbc")

proc initPairMastery(): seq[PairMastery] =
  result = @[]
  result.add PairMastery(pairGroup: "gd/gr", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: "Ctrl+o/Ctrl+i", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: "*/#", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: ";/,", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: "ss/sS/sg", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: "n/N", totalAttempts: 0, correctCount: 0, retestQueue: @[])
  result.add PairMastery(pairGroup: "gcc/gbc", totalAttempts: 0, correctCount: 0, retestQueue: @[])



# ── Skill Tree Init ───────────────────────────────────────────────────────────

proc initSkillNodes(drills: seq[DrillChallenge]): seq[SkillNode] =
  result = @[]
  for d in drills:
    result.add SkillNode(
      shortcut: d.shortcut, name: d.description,
      tier: d.tier, drillId: d.id,
      mastered: false, struggling: false)

# ── Input System ──────────────────────────────────────────────────────────────

proc resetInputBuffer(game: var Game) =
  game.inputBuffer = ""
  game.inputTimer = 0.0

proc isCtrlDown(): bool =
  isKeyDown(KeyboardKey.LeftControl) or isKeyDown(KeyboardKey.RightControl) or ctrlModActive

proc updateInputBuffer(game: var Game, expected: string): (bool, bool) =
  ## Returns (complete, failed) — did we match or definitely fail?
  let dt = getFrameTime()
  if game.inputBuffer.len > 0:
    game.inputTimer += dt

  var keyPressed = false

  # Check Ctrl combos first
  if isCtrlDown():
    var key = getKeyPressed()
    while key != KeyboardKey.Null:
      if key in {KeyboardKey.LeftControl, KeyboardKey.RightControl,
                 KeyboardKey.LeftShift, KeyboardKey.RightShift,
                 KeyboardKey.LeftAlt, KeyboardKey.RightAlt}:
        key = getKeyPressed()
        continue

      let keyChar = case key
        of KeyboardKey.A: "a"
        of KeyboardKey.B: "b"
        of KeyboardKey.C: "c"
        of KeyboardKey.D: "d"
        of KeyboardKey.E: "e"
        of KeyboardKey.F: "f"
        of KeyboardKey.G: "g"
        of KeyboardKey.H: "h"
        of KeyboardKey.I: "i"
        of KeyboardKey.J: "j"
        of KeyboardKey.K: "k"
        of KeyboardKey.L: "l"
        of KeyboardKey.M: "m"
        of KeyboardKey.N: "n"
        of KeyboardKey.O: "o"
        of KeyboardKey.P: "p"
        of KeyboardKey.Q: "q"
        of KeyboardKey.R: "r"
        of KeyboardKey.S: "s"
        of KeyboardKey.T: "t"
        of KeyboardKey.U: "u"
        of KeyboardKey.V: "v"
        of KeyboardKey.W: "w"
        of KeyboardKey.X: "x"
        of KeyboardKey.Y: "y"
        of KeyboardKey.Z: "z"
        else: ""

      if keyChar.len > 0:
        keyPressed = true
        if game.inputBuffer == "<C-" and keyChar == "w" and expected.startsWith("<C-w>"):
          game.inputBuffer = "<C-w>"
        else:
          game.inputBuffer = "<C-" & keyChar & ">"
        game.inputTimer = 0.0
      key = getKeyPressed()
  else:
    # Space = leader key
    if isKeyPressed(KeyboardKey.Space):
      keyPressed = true
      if game.inputBuffer == "" or game.inputBuffer == "<leader>":
        game.inputBuffer = "<leader>"
      else:
        game.inputBuffer &= " "
      game.inputTimer = 0.0

    # Character input
    var ch = getCharPressed()
    while ch != 0:
      keyPressed = true
      let c = chr(ch)
      game.inputBuffer &= $c
      game.inputTimer = 0.0
      ch = getCharPressed()

    # Special keys (brackets)
    if not keyPressed:
      var key = getKeyPressed()
      while key != KeyboardKey.Null:
        if key in {KeyboardKey.LeftControl, KeyboardKey.RightControl,
                   KeyboardKey.LeftShift, KeyboardKey.RightShift,
                   KeyboardKey.LeftAlt, KeyboardKey.RightAlt}:
          key = getKeyPressed()
          continue
        case key
        of KeyboardKey.LeftBracket:
          if not isCtrlDown():
            keyPressed = true
            game.inputBuffer &= "["
            game.inputTimer = 0.0
        of KeyboardKey.RightBracket:
          if not isCtrlDown():
            keyPressed = true
            game.inputBuffer &= "]"
            game.inputTimer = 0.0
        else: discard
        key = getKeyPressed()

  if game.inputBuffer.len == 0:
    return (false, false)

  # Exact match
  if game.inputBuffer == expected:
    return (true, false)

  # Prefix match — wait for more input
  if expected.startsWith(game.inputBuffer):
    if game.inputTimer > InputTimeout and not keyPressed:
      return (false, true)
    return (false, false)

  # <C-w>X sequences need extra time
  if game.inputBuffer == "<C-w>" and expected.startsWith("<C-w>"):
    if game.inputTimer > InputTimeout and not keyPressed:
      return (false, true)
    return (false, false)

  # Not a prefix — fail
  return (false, true)

proc drainInput() =
  while getKeyPressed() != KeyboardKey.Null: discard
  while getCharPressed() != 0: discard

proc sessionTime(game: Game): float =
  return epochTime() - game.sessionStart

# ── Practice Selection Init (forward) ─────────────────────────────────────────

proc initPracticeSelected(game: var Game)
proc practiceSelectedCount(game: Game): int

# ── Update Logic ──────────────────────────────────────────────────────────────

proc refreshDrillVariant(game: var Game) =
  ## Generate a procedural variant for the current drill if applicable
  if game.drillIdx < game.drillQueue.len and game.cachedDrillIdx != game.drillIdx:
    let baseDrill = game.drills[game.drillQueue[game.drillIdx]]
    let stats = game.drillStats[baseDrill.id]
    game.cachedDrill = maybeGenerateVariant(game.rng, baseDrill, stats)
    game.cachedDrillIdx = game.drillIdx

proc currentDrill(game: Game): DrillChallenge =
  if game.cachedDrillIdx == game.drillIdx and game.drillIdx < game.drillQueue.len:
    return game.cachedDrill
  if game.drillIdx < game.drillQueue.len:
    return game.drills[game.drillQueue[game.drillIdx]]
  return game.drills[0]

proc currentPairQ(game: Game): PairQuestion =
  if game.pairIdx < game.pairQueue.len:
    return game.pairQuestions[game.pairQueue[game.pairIdx]]
  return game.pairQuestions[0]

proc currentWorkflowStep(game: Game): WorkflowStep =
  let wf = game.workflows[game.currentWorkflow]
  if game.currentStep < wf.steps.len:
    return wf.steps[game.currentStep]
  return wf.steps[0]

proc activateMenuMode(game: var Game, i: int) =
  case i
  of 0:  # Skill Drill
    game.practiceMode = false
    game.updateTierAccuracy()
    game.checkTierUnlock()
    game.buildDrillQueue(game.sessionTime)
    game.cachedDrillIdx = -1  # invalidate cache
    if game.drillQueue.len > 0:
      game.refreshDrillVariant()
      game.screen = scrDrillPlaying
      game.comboCount = 0
      game.comboActive = false
      game.resetInputBuffer()
      showSoftKeyboard()
  of 1:  # Workflow Simulator
    game.currentWorkflow = 0
    game.currentStep = 0
    game.stepsCompleted = newSeq[bool](game.workflows[0].steps.len)
    game.screen = scrWorkflowPlaying
    game.resetInputBuffer()
    showSoftKeyboard()
  of 2:  # Pair Showdown
    game.buildPairQueue()
    if game.pairQueue.len > 0:
      game.screen = scrPairPlaying
  of 3:  # Skill Tree
    game.updateTierAccuracy()
    game.checkTierUnlock()
    for j in 0..<game.skillNodes.len:
      let s = game.drillStats[game.skillNodes[j].drillId]
      let acc = drillAccuracy(s)
      game.skillNodes[j].mastered = s.totalAttempts >= 3 and acc >= 0.8
      game.skillNodes[j].struggling = s.totalAttempts >= 2 and acc < 0.6
    game.screen = scrSkillTree
  of 4:  # Custom Practice
    game.initPracticeSelected()
    game.screen = scrPracticeSelect
  else: discard

proc updateMainMenu(game: var Game) =
  hideSoftKeyboard()
  if isKeyPressed(KeyboardKey.H) or isKeyPressed(KeyboardKey.Slash):
    game.screen = scrHelp
    return
  # Keyboard: 1-5
  let menuKeys = [KeyboardKey.One, KeyboardKey.Two, KeyboardKey.Three, KeyboardKey.Four, KeyboardKey.Five]
  for i in 0..4:
    if isKeyPressed(menuKeys[i]):
      game.activateMenuMode(i)
      return
  # Touch: click on mode cards (same layout as drawMainMenu)
  if isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    let cardW = 400; let cardH = 90; let gap = 16
    let startX = (ScreenW - cardW * 2 - gap) div 2; let startY = 130
    for i in 0..4:
      let col = i mod 2; let row = i div 2
      let x = float32(startX + col * (cardW + gap))
      let y = float32(startY + row * (cardH + gap))
      if clickedIn(x, y, float32(cardW), float32(cardH)):
        game.activateMenuMode(i)
        return

proc updateHelp(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape) or isKeyPressed(KeyboardKey.H) or isKeyPressed(KeyboardKey.Slash):
    game.screen = scrMainMenu
  # Touch: tap anywhere to go back
  elif isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    game.screen = scrMainMenu

proc updateSkillTree(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu

proc updateDrillPlaying(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    game.resetInputBuffer()
    hideSoftKeyboard()
    return
  if isKeyOrTouch(KeyboardKey.Tab):
    game.viewMode = if game.viewMode == vmWord: vmChar else: vmWord
    return

  let drill = game.currentDrill()
  let (complete, failed) = game.updateInputBuffer(drill.shortcut)

  if complete:
    game.recordAttempt(drill.id, true, game.sessionTime)
    let baseScore = priorityScore(drill.priority)
    var pts = baseScore
    game.comboCount += 1
    if game.comboCount >= ComboThreshold:
      game.comboActive = true
      pts = int(float(pts) * ComboMultiplier)
    game.score += pts
    game.grantXp(drillXpReward(drill.priority, game.comboActive))
    game.flashTimer = FlashDuration
    game.autoAdvTimer = AutoAdvanceDelay
    game.screen = scrDrillCorrect
  elif failed:
    game.feedbackTyped = game.inputBuffer
    game.feedbackCorrect = drill.shortcut
    game.feedbackMnemonic = drill.mnemonic
    game.recordAttempt(drill.id, false, game.sessionTime)
    game.comboCount = 0
    game.comboActive = false
    game.requeueDrill(game.drillQueue[game.drillIdx])
    game.flashTimer = FlashDuration
    game.feedbackTimer = FeedbackDuration
    game.screen = scrDrillWrong
    game.resetInputBuffer()

proc updateDrillCorrect(game: var Game) =
  let dt = getFrameTime()
  game.flashTimer -= dt
  game.autoAdvTimer -= dt
  if game.autoAdvTimer <= 0:
    game.drillIdx += 1
    game.resetInputBuffer()
    drainInput()
    if game.drillIdx >= game.drillQueue.len:
      game.screen = scrDrillComplete
    else:
      game.refreshDrillVariant()
      game.screen = scrDrillPlaying

proc updateDrillWrong(game: var Game) =
  let dt = getFrameTime()
  game.flashTimer -= dt
  game.feedbackTimer -= dt
  if game.feedbackTimer <= 0:
    game.drillIdx += 1
    game.resetInputBuffer()
    drainInput()
    if game.drillIdx >= game.drillQueue.len:
      game.screen = scrDrillComplete
    else:
      game.refreshDrillVariant()
      game.screen = scrDrillPlaying

proc updateDrillComplete(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Enter) or isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    hideSoftKeyboard()
  elif isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    game.screen = scrMainMenu
    hideSoftKeyboard()

proc updateWorkflowPlaying(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    game.resetInputBuffer()
    hideSoftKeyboard()
    return
  if isKeyOrTouch(KeyboardKey.Tab):
    game.viewMode = if game.viewMode == vmWord: vmChar else: vmWord
    return

  let wf = game.workflows[game.currentWorkflow]
  let step = wf.steps[game.currentStep]
  let (complete, failed) = game.updateInputBuffer(step.shortcut)

  if complete:
    game.stepsCompleted[game.currentStep] = true
    let pts = 30
    game.score += pts
    game.grantXp(15)
    game.flashTimer = FlashDuration
    game.autoAdvTimer = AutoAdvanceDelay * 0.8
    game.screen = scrWorkflowStepDone
  elif failed:
    game.flashTimer = FlashDuration * 0.5
    game.resetInputBuffer()
    drainInput()

proc updateWorkflowStepDone(game: var Game) =
  let dt = getFrameTime()
  game.flashTimer -= dt
  game.autoAdvTimer -= dt
  if game.autoAdvTimer <= 0:
    game.currentStep += 1
    game.resetInputBuffer()
    drainInput()
    let wf = game.workflows[game.currentWorkflow]
    if game.currentStep >= wf.steps.len:
      game.screen = scrWorkflowComplete
    else:
      game.screen = scrWorkflowPlaying

proc updateWorkflowComplete(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Enter):
    # Next workflow
    game.currentWorkflow += 1
    if game.currentWorkflow >= game.workflows.len:
      game.currentWorkflow = 0
      game.screen = scrMainMenu
      hideSoftKeyboard()
    else:
      game.currentStep = 0
      game.stepsCompleted = newSeq[bool](game.workflows[game.currentWorkflow].steps.len)
      game.screen = scrWorkflowPlaying
      game.resetInputBuffer()
  elif isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    hideSoftKeyboard()
  elif isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    game.screen = scrMainMenu
    hideSoftKeyboard()

proc updatePairPlaying(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    return

  let q = game.currentPairQ()
  var chosen = '\0'
  if isKeyPressed(KeyboardKey.A):
    chosen = 'A'
  elif isKeyPressed(KeyboardKey.B):
    chosen = 'B'

  # Touch: click on card A or card B (same layout as drawPairScreen)
  if chosen == '\0' and isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    let cardW: int32 = 380; let cardH: int32 = 200; let gap: int32 = 40
    let totalW = cardW * 2 + gap
    let startX = (ScreenW - totalW) div 2
    let cardY: int32 = 180
    let bx = startX + cardW + gap
    if clickedIn(float32(startX), float32(cardY), float32(cardW), float32(cardH)):
      chosen = 'A'
    elif clickedIn(float32(bx), float32(cardY), float32(cardW), float32(cardH)):
      chosen = 'B'

  if chosen != '\0':
    game.lastPairChoice = chosen
    let correct = chosen == q.correctChoice
    game.recordPairAttempt(game.pairQueue[game.pairIdx], correct)
    if correct:
      let pts = 40
      game.score += pts
      game.grantXp(20)
      game.comboCount += 1
    else:
      game.comboCount = 0
    game.feedbackTimer = FeedbackDuration
    game.flashTimer = FlashDuration
    game.screen = scrPairFeedback

proc updatePairFeedback(game: var Game) =
  let dt = getFrameTime()
  game.flashTimer -= dt
  game.feedbackTimer -= dt
  if game.feedbackTimer <= 0:
    game.pairIdx += 1
    if game.pairIdx >= game.pairQueue.len:
      game.screen = scrPairComplete
    else:
      game.screen = scrPairPlaying

proc updatePairComplete(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Enter) or isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
  elif isTouchDevice and isMouseButtonPressed(MouseButton.Left):
    game.screen = scrMainMenu

# ── Practice Selection ────────────────────────────────────────────────────────

proc initPracticeSelected(game: var Game) =
  game.practiceSelected = newSeq[bool](game.drills.len)
  for i in 0..<game.drills.len:
    game.practiceSelected[i] = true  # all selected by default
  game.practiceTierFilter = -1  # show all
  game.practiceScrollY = 0

proc practiceSelectedCount(game: Game): int =
  for sel in game.practiceSelected:
    if sel: result += 1

proc updatePracticeSelect(game: var Game) =
  if isKeyOrTouch(KeyboardKey.Escape):
    game.screen = scrMainMenu
    return

  # Drain keys and check for number toggles or action keys
  if isKeyPressed(KeyboardKey.A):
    # Select all (visible in current filter)
    for i in 0..<game.drills.len:
      if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
        game.practiceSelected[i] = true
    return

  if isKeyPressed(KeyboardKey.N):
    # Select none
    for i in 0..<game.drills.len:
      if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
        game.practiceSelected[i] = false
    return

  if isKeyPressed(KeyboardKey.S):
    # Select struggling only (<60% accuracy)
    for i in 0..<game.drills.len:
      if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
        let acc = drillAccuracy(game.drillStats[i])
        game.practiceSelected[i] = game.drillStats[i].totalAttempts >= 2 and acc < 0.6
    return

  # Tier filters: F1-F4 or 1-4
  let filterKeys = [KeyboardKey.F1, KeyboardKey.F2, KeyboardKey.F3, KeyboardKey.F4]
  for t in 0..3:
    if isKeyPressed(filterKeys[t]):
      game.practiceTierFilter = if game.practiceTierFilter == t: -1 else: t
      game.practiceScrollY = 0
      return

  # Enter = start practice with selected drills
  if isKeyOrTouch(KeyboardKey.Enter):
    if game.practiceSelectedCount > 0:
      game.practiceMode = true
      game.cachedDrillIdx = -1
      game.buildDrillQueue(game.sessionTime, game.practiceSelected)
      if game.drillQueue.len > 0:
        game.refreshDrillVariant()
        game.screen = scrDrillPlaying
        game.comboCount = 0
        game.comboActive = false
        game.resetInputBuffer()
        showSoftKeyboard()
      return

  # Scroll with up/down arrows
  if isKeyPressed(KeyboardKey.Up) or isKeyPressed(KeyboardKey.K):
    game.practiceScrollY = max(game.practiceScrollY - 1, 0)
  if isKeyPressed(KeyboardKey.Down) or isKeyPressed(KeyboardKey.J):
    game.practiceScrollY += 1

  # Click-based toggle on drill rows (touch/mouse)
  if isMouseButtonPressed(MouseButton.Left):
    let pos = getMousePosition()
    let listX = 170.0'f32
    let listY = 90.0'f32
    let rowH = 32.0'f32
    let listW = 560.0'f32
    let maxVisible = 16

    if pos.x >= listX and pos.x <= listX + listW and pos.y >= listY:
      # Determine which visible drill was clicked
      var visIdx = 0
      for i in 0..<game.drills.len:
        if game.practiceTierFilter != -1 and ord(game.drills[i].tier) != game.practiceTierFilter:
          continue
        if visIdx < game.practiceScrollY:
          visIdx += 1
          continue
        if visIdx - game.practiceScrollY >= maxVisible:
          break
        let y = listY + float32(visIdx - game.practiceScrollY) * rowH
        if pos.y >= y and pos.y < y + rowH:
          game.practiceSelected[i] = not game.practiceSelected[i]
          return
        visIdx += 1

    # Tier filter buttons in left sidebar
    let tierBtnX = 20.0'f32
    let tierBtnW = 120.0'f32
    let tierBtnH = 36.0'f32
    let tierStartY = 120.0'f32
    # "All" button
    if pos.x >= tierBtnX and pos.x <= tierBtnX + tierBtnW:
      if pos.y >= tierStartY - 40 and pos.y < tierStartY - 40 + tierBtnH:
        game.practiceTierFilter = -1
        game.practiceScrollY = 0
        return
      for t in 0..3:
        let ty = tierStartY + float32(t) * (tierBtnH + 8)
        if pos.y >= ty and pos.y < ty + tierBtnH:
          game.practiceTierFilter = if game.practiceTierFilter == t: -1 else: t
          game.practiceScrollY = 0
          return

    # Bottom action buttons
    let btnY = float32(ScreenH - 60)
    let btnH = 40.0'f32
    let btnW = 140.0'f32
    let btnStartX = 170.0'f32
    let btnGap = 20.0'f32
    if pos.y >= btnY and pos.y < btnY + btnH:
      # [Select All]
      if pos.x >= btnStartX and pos.x < btnStartX + btnW:
        for i in 0..<game.drills.len:
          if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
            game.practiceSelected[i] = true
        return
      # [None]
      if pos.x >= btnStartX + btnW + btnGap and pos.x < btnStartX + btnW * 2 + btnGap:
        for i in 0..<game.drills.len:
          if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
            game.practiceSelected[i] = false
        return
      # [Struggling]
      if pos.x >= btnStartX + (btnW + btnGap) * 2 and pos.x < btnStartX + btnW * 3 + btnGap * 2:
        for i in 0..<game.drills.len:
          if game.practiceTierFilter == -1 or ord(game.drills[i].tier) == game.practiceTierFilter:
            let acc = drillAccuracy(game.drillStats[i])
            game.practiceSelected[i] = game.drillStats[i].totalAttempts >= 2 and acc < 0.6
        return
      # [START]
      let startBtnX = float32(ScreenW) - 170.0
      if pos.x >= startBtnX and pos.x < startBtnX + btnW:
        if game.practiceSelectedCount > 0:
          game.practiceMode = true
          game.cachedDrillIdx = -1
          game.buildDrillQueue(game.sessionTime, game.practiceSelected)
          if game.drillQueue.len > 0:
            game.refreshDrillVariant()
            game.screen = scrDrillPlaying
            game.comboCount = 0
            game.comboActive = false
            game.resetInputBuffer()
            showSoftKeyboard()
        return

proc drawPracticeSelect(game: Game) =
  clearBackground(colBase)

  let title = "Custom Practice"
  let tw = measureText(title, 28)
  drawText(title, int32((ScreenW - tw) div 2), 20'i32, 28'i32, colMauve)

  let subtitle = "Select shortcuts to practice"
  let stw = measureText(subtitle, 16)
  drawText(subtitle, int32((ScreenW - stw) div 2), 55'i32, 16'i32, colSubtext)

  # ── Left sidebar: Tier filters ──
  let tierBtnX = 20
  let tierBtnW = 120
  let tierBtnH = 36
  let tierStartY = 120
  let tierNames = ["All", "T1:Fund", "T2:Power", "T3:LazyV", "T4:WFlow"]
  let tierColors = [colOverlay, colGreen, colBlue, colMauve, colYellow]

  drawText("TIERS", int32(tierBtnX), 90'i32, 16'i32, colSubtext)

  # "All" button
  let allActive = game.practiceTierFilter == -1
  let allBg = if allActive: colSurface2 else: colSurface0
  drawRectangleRounded(
    Rectangle(x: float32(tierBtnX), y: float32(tierStartY - 40), width: float32(tierBtnW), height: float32(tierBtnH)),
    0.3, 4, allBg)
  drawText(tierNames[0], int32(tierBtnX + 10), int32(tierStartY - 30), 16'i32,
    if allActive: colText else: colOverlay)

  for t in 0..3:
    let y = tierStartY + t * (tierBtnH + 8)
    let active = game.practiceTierFilter == t
    let bg = if active: colSurface2 else: colSurface0
    drawRectangleRounded(
      Rectangle(x: float32(tierBtnX), y: float32(y), width: float32(tierBtnW), height: float32(tierBtnH)),
      0.3, 4, bg)
    drawRectangle(int32(tierBtnX), int32(y), 4'i32, int32(tierBtnH), tierColors[t + 1])
    drawText(tierNames[t + 1], int32(tierBtnX + 10), int32(y + 10), 14'i32,
      if active: colText else: colOverlay)

  # ── Center: Shortcut list ──
  let listX = 170
  let listY = 90
  let rowH = 32
  let listW = 560
  let maxVisible = 16

  var visIdx = 0
  var drawnCount = 0
  for i in 0..<game.drills.len:
    let drill = game.drills[i]
    if game.practiceTierFilter != -1 and ord(drill.tier) != game.practiceTierFilter:
      continue
    if visIdx < game.practiceScrollY:
      visIdx += 1
      continue
    if drawnCount >= maxVisible:
      break

    let y = listY + drawnCount * rowH
    let selected = game.practiceSelected[i]
    let rowBg = if drawnCount mod 2 == 0: colSurface0 else: colBase
    drawRectangle(int32(listX), int32(y), int32(listW), int32(rowH), rowBg)

    # Checkbox
    let checkMark = if selected: "[x]" else: "[ ]"
    let checkCol = if selected: colGreen else: colOverlay
    drawText(checkMark, int32(listX + 8), int32(y + 8), 14'i32, checkCol)

    # Shortcut
    drawText(drill.shortcut, int32(listX + 50), int32(y + 8), 14'i32, colXpBar)

    # Description (truncated)
    let desc = if drill.description.len > 35: drill.description[0..34] & "..." else: drill.description
    drawText(desc, int32(listX + 130), int32(y + 8), 14'i32, colSubtext)

    # Tier badge
    let tLabel = "T" & $(ord(drill.tier) + 1)
    let tCol = tierColor(drill.tier)
    drawText(tLabel, int32(listX + listW - 40), int32(y + 8), 14'i32, tCol)

    # Accuracy (if attempted)
    let stats = game.drillStats[i]
    if stats.totalAttempts > 0:
      let acc = int(drillAccuracy(stats) * 100)
      let accText = $acc & "%"
      let accCol = if acc >= 80: colGreen elif acc >= 50: colYellow else: colRed
      let aw = measureText(accText, 12)
      drawText(accText, int32(listX + listW - 80 - aw), int32(y + 10), 12'i32, accCol)

    visIdx += 1
    drawnCount += 1

  # ── Right sidebar: Summary ──
  let sumX = ScreenW - 170
  drawText("SUMMARY", int32(sumX + 10), 90'i32, 16'i32, colSubtext)

  let selCount = game.practiceSelectedCount
  let selText = $selCount & "/" & $game.drills.len
  drawText(selText, int32(sumX + 10), 120'i32, 22'i32, colText)
  drawText("selected", int32(sumX + 10), 148'i32, 14'i32, colOverlay)

  # Per-tier counts
  var tcy = 180
  for t in 0..3:
    var tierSel = 0
    var tierTotal = 0
    for i in 0..<game.drills.len:
      if ord(game.drills[i].tier) == t:
        tierTotal += 1
        if game.practiceSelected[i]: tierSel += 1
    let tText = "T" & $(t + 1) & ": " & $tierSel & "/" & $tierTotal
    drawText(tText, int32(sumX + 10), int32(tcy), 14'i32, tierColor(SkillTier(t)))
    tcy += 22

  # ── Bottom bar: Action buttons ──
  let btnY = ScreenH - 60
  let btnH = 40
  let btnW = 140
  let btnStartX = listX
  let btnGap = 20

  let actions = ["Select All", "None", "Struggling"]
  let actionCols = [colSubtext, colSubtext, colRed]
  for a in 0..2:
    let bx = btnStartX + a * (btnW + btnGap)
    drawRectangleRounded(
      Rectangle(x: float32(bx), y: float32(btnY), width: float32(btnW), height: float32(btnH)),
      0.3, 4, colSurface0)
    let atw = measureText(actions[a], 16)
    drawText(actions[a], int32(bx + (btnW - atw) div 2), int32(btnY + 12), 16'i32, actionCols[a])

  # START button (prominent)
  let startBtnX = ScreenW - 170
  let startEnabled = selCount > 0
  let startBg = if startEnabled: colGreen else: colSurface1
  let startFg = if startEnabled: colBase else: colOverlay
  drawRectangleRounded(
    Rectangle(x: float32(startBtnX), y: float32(btnY), width: float32(btnW), height: float32(btnH)),
    0.3, 4, startBg)
  let startLabel = "START"
  let slw = measureText(startLabel, 20)
  drawText(startLabel, int32(startBtnX + (btnW - slw) div 2), int32(btnY + 10), 20'i32, startFg)

  # Help hints
  let hintText = "A=All  N=None  S=Struggling  F1-F4=Filter  Enter=Start  ESC=Back"
  let htw = measureText(hintText, 12)
  drawText(hintText, int32((ScreenW - htw) div 2), int32(ScreenH - 16), 12'i32, colOverlay)

# Forward declarations for VNode view functions
proc drawMargins(game: Game)

# ── Drawing Helpers ───────────────────────────────────────────────────────────

proc drawTopBar(game: Game) =
  drawRectangle(0'i32, 0'i32, ScreenW, TopBarH, colSurface0)

  # Mode tabs
  let modes = ["1:Drill", "2:Wflow", "3:Pairs", "4:Tree", "5:Prac"]
  let modeColors = [colGreen, colBlue, colMauve, colYellow, colTeal]
  let tabW = 86
  for i in 0..4:
    let x = 10 + i * (tabW + 5)
    let isActive = case game.screen
      of scrDrillPlaying, scrDrillCorrect, scrDrillWrong, scrDrillShowAnswer,
         scrDrillFeedback, scrDrillComplete: i == 0
      of scrWorkflowPlaying, scrWorkflowStepDone, scrWorkflowComplete: i == 1
      of scrPairPlaying, scrPairFeedback, scrPairComplete: i == 2
      of scrSkillTree: i == 3
      of scrPracticeSelect: i == 4
      else: false
    let col = if isActive: modeColors[i] else: Color(r: modeColors[i].r, g: modeColors[i].g, b: modeColors[i].b, a: 60)
    drawRectangleRounded(
      Rectangle(x: float32(x), y: 6, width: float32(tabW), height: 28),
      0.3, 4, col)
    let textCol = if isActive: colBase else: colText
    let tw = measureText(modes[i], 14)
    drawText(modes[i], int32(x + (tabW - tw) div 2), 12'i32, 14'i32, textCol)

  # XP bar (below tabs)
  let xpBarX = 10
  let xpBarY = 38
  let xpBarW = 465  # same width as 5 tabs
  let xpBarH = 10
  drawRectangleRounded(
    Rectangle(x: float32(xpBarX), y: float32(xpBarY), width: float32(xpBarW), height: float32(xpBarH)),
    0.5, 4, colXpBg)
  let fillW = int(float(xpBarW) * game.xpProgress)
  if fillW > 0:
    drawRectangleRounded(
      Rectangle(x: float32(xpBarX), y: float32(xpBarY), width: float32(fillW), height: float32(xpBarH)),
      0.5, 4, colXpBar)

  # Level badge
  let levelText = "LV " & $game.level
  let lvw = measureText(levelText, 16)
  drawRectangleRounded(
    Rectangle(x: float32(xpBarX + xpBarW + 6), y: float32(xpBarY - 2), width: float32(lvw + 12), height: 14),
    0.5, 4, colXpBar)
  drawText(levelText, int32(xpBarX + xpBarW + 12), int32(xpBarY - 1), 12'i32, colBase)

  # Combo counter
  if game.comboActive:
    let comboText = "COMBO x" & $game.comboCount
    let cw = measureText(comboText, 20)
    drawText(comboText, int32(ScreenW - cw - 140), 8'i32, 20'i32, colPeach)

  # Score
  let scoreText = $game.score & " XP"
  let sw = measureText(scoreText, 22)
  drawText(scoreText, int32(ScreenW - sw - 15), 8'i32, 22'i32, colYellow)

  # Level up animation
  if game.levelUpTimer > 0:
    let alpha = uint8(min(game.levelUpTimer / LevelUpDuration * 255, 255))
    let luText = "LEVEL UP! LV " & $game.level
    let luw = measureText(luText, 28)
    drawText(luText, int32((ScreenW - luw) div 2), 30'i32, 28'i32,
      Color(r: 255, g: 220, b: 0, a: alpha))

proc drawGrid(game: Game, grid: CellGrid, cursorR, cursorC, targetR, targetC: int) =
  drawRectangle(int32(GridX - 4), int32(GridY - 4), int32(GridW + 8), int32(GridH + 8), colSurface0)

  # Pulsing glow intensity (0.5 to 1.0 oscillation)
  let pulse = 0.85 + 0.12 * sin(raylib.getTime() * PI).float  # 0.5Hz gentle breathe

  for row in 0..<GridRows:
    let lineNum = $(row + 1)
    let lnW = measureText(lineNum, 18)
    drawText(lineNum, int32(GridX - 30 - lnW div 2), int32(GridY + row * CellSize + 25), 18'i32, colOverlay)

    for col in 0..<GridCols:
      let x = GridX + col * CellSize
      let y = GridY + row * CellSize
      let tok = grid[row][col]

      let isCursor = row == cursorR and col == cursorC
      let isTarget = row == targetR and col == targetC

      # Cell background — vibrant fills for cursor/target
      var cellBg = colSurface1
      if isCursor:
        cellBg = Color(r: 0, g: 230, b: 64, a: uint8(100.0 * pulse))  # bright green glow
      elif isTarget:
        cellBg = Color(r: 255, g: 200, b: 0, a: uint8(100.0 * pulse))  # gold glow

      drawRectangle(int32(x + 2), int32(y + 2), int32(CellSize - 4), int32(CellSize - 4), cellBg)

      # Bold borders for cursor/target — 3px thick
      if isCursor:
        drawRectangleLines(
          Rectangle(x: float32(x), y: float32(y), width: float32(CellSize), height: float32(CellSize)),
          3.0, colGreen)
      elif isTarget:
        drawRectangleLines(
          Rectangle(x: float32(x), y: float32(y), width: float32(CellSize), height: float32(CellSize)),
          3.0, colYellow)

      # Token text — larger font for readability
      if tok.text.len > 0:
        let fontSize: int32 = if tok.text.len > 6: 14 elif tok.text.len > 4: 16 else: 18
        let tw = measureText(tok.text, fontSize)
        let tx = x + (CellSize - tw) div 2
        let ty = y + (CellSize - fontSize) div 2
        drawText(tok.text, int32(tx), int32(ty), fontSize, tokenColor(tok.kind))

  # Cursor label — "HERE" badge
  let cursorX = GridX + cursorC * CellSize
  let cursorY = GridY + cursorR * CellSize
  let hereLabel = "HERE"
  let hlw = measureText(hereLabel, 11)
  drawRectangleRounded(
    Rectangle(x: float32(cursorX + CellSize div 2 - hlw div 2 - 4), y: float32(cursorY - 14), width: float32(hlw + 8), height: 14),
    0.5, 4, colGreen)
  drawText(hereLabel, int32(cursorX + CellSize div 2 - hlw div 2), int32(cursorY - 13), 11'i32, colBase)

  # Target label — "GO" badge
  let targetX = GridX + targetC * CellSize
  let targetY = GridY + targetR * CellSize
  let goLabel = "GO"
  let glw = measureText(goLabel, 11)
  drawRectangleRounded(
    Rectangle(x: float32(targetX + CellSize div 2 - glw div 2 - 4), y: float32(targetY - 14), width: float32(glw + 8), height: 14),
    0.5, 4, colYellow)
  drawText(goLabel, int32(targetX + CellSize div 2 - glw div 2), int32(targetY - 13), 11'i32, colBase)

proc tokenCharStart(grid: CellGrid, row, col: int): int =
  ## Returns the character offset where token at (row, col) starts
  var pos = 0
  for c in 0..<col:
    let t = grid[row][c]
    if t.text.len > 0:
      pos += t.text.len + 1  # token text + 1 space separator
    else:
      pos += 1  # empty token = 1 space
  return pos

proc drawCharGrid(game: Game, grid: CellGrid, cursorR, cursorC, targetR, targetC: int) =
  let charGridW = CharCellW * CharGridMaxCols + 40
  let charGridH = CharCellH * GridRows
  let charGridY = GridY + 10

  # Background
  drawRectangle(int32(CharGridX - 4), int32(charGridY - 4),
    int32(charGridW + 8), int32(charGridH + 8), colSurface0)

  # Compute cursor/target char positions
  let cursorCharCol = tokenCharStart(grid, cursorR, cursorC)
  let cursorCharLen = max(grid[cursorR][cursorC].text.len, 1)
  let targetCharCol = tokenCharStart(grid, targetR, targetC)
  let targetCharLen = max(grid[targetR][targetC].text.len, 1)

  for row in 0..<GridRows:
    let y = charGridY + row * CharCellH

    # Line number
    let lineNum = $(row + 1)
    let lnW = measureText(lineNum, 14)
    drawText(lineNum, int32(CharGridX - 8 - lnW), int32(y + 5), 14'i32, colOverlay)

    # Cursor row highlight (subtle)
    if row == cursorR or row == targetR:
      let bgAlpha: uint8 = 25
      drawRectangle(int32(CharGridX), int32(y), int32(charGridW), int32(CharCellH),
        Color(r: 205, g: 214, b: 244, a: bgAlpha))

    # Draw each character
    var charIdx = 0
    for col in 0..<GridCols:
      let tok = grid[row][col]
      let color = tokenColor(tok.kind)

      if tok.text.len > 0:
        for chi in 0..<tok.text.len:
          if charIdx >= CharGridMaxCols: break
          let cx = CharGridX + charIdx * CharCellW
          let ch = $tok.text[chi]

          # Highlight cursor character range
          if row == cursorR and charIdx >= cursorCharCol and charIdx < cursorCharCol + cursorCharLen:
            drawRectangle(int32(cx), int32(y), int32(CharCellW), int32(CharCellH),
              Color(r: 0, g: 230, b: 64, a: 120))
          # Highlight target character range
          elif row == targetR and charIdx >= targetCharCol and charIdx < targetCharCol + targetCharLen:
            drawRectangle(int32(cx), int32(y), int32(CharCellW), int32(CharCellH),
              Color(r: 255, g: 200, b: 0, a: 120))

          drawText(ch, int32(cx + 1), int32(y + 4), CharFontSize, color)
          charIdx += 1

        # Space after token
        if charIdx < CharGridMaxCols:
          charIdx += 1
      else:
        # Empty token = skip a space
        if charIdx < CharGridMaxCols:
          charIdx += 1

  # Cursor block outline
  let cursorX = CharGridX + cursorCharCol * CharCellW
  let cursorY = charGridY + cursorR * CharCellH
  drawRectangleLines(
    Rectangle(x: float32(cursorX), y: float32(cursorY),
      width: float32(cursorCharLen * CharCellW), height: float32(CharCellH)),
    2.0, colGreen)

  # Target block outline
  let targetX = CharGridX + targetCharCol * CharCellW
  let targetY = charGridY + targetR * CharCellH
  drawRectangleLines(
    Rectangle(x: float32(targetX), y: float32(targetY),
      width: float32(targetCharLen * CharCellW), height: float32(CharCellH)),
    2.0, colYellow)

  # Column ruler at top
  var rulerStr = ""
  for i in 0..<CharGridMaxCols:
    if i mod 10 == 0: rulerStr &= $((i div 10) mod 10)
    elif i mod 5 == 0: rulerStr &= "+"
    else: rulerStr &= "."
  drawText(rulerStr, int32(CharGridX), int32(charGridY - 14), 10'i32, Color(r: 108, g: 112, b: 134, a: 120))

  # View mode indicator
  let modeLabel = "CHAR VIEW (Tab=toggle)"
  let mlw = measureText(modeLabel, 12)
  drawRectangleRounded(
    Rectangle(x: float32(CharGridX + charGridW - mlw - 16), y: float32(charGridY + 2), width: float32(mlw + 12), height: 18),
    0.5, 4, colMauve)
  drawText(modeLabel, int32(CharGridX + charGridW - mlw - 10), int32(charGridY + 4), 12'i32, colBase)

proc drawScopeBadge(scope: ShortcutScope) =
  let label = scopeLabel(scope)
  let col = scopeColor(scope)
  let tw = measureText(label, 14)
  let x = GridX + GridW - tw - 16
  let y = GridY + 6
  drawRectangleRounded(
    Rectangle(x: float32(x - 4), y: float32(y - 2), width: float32(tw + 8), height: 20),
    0.5, 4, col)
  drawText(label, int32(x), int32(y), 14'i32, colBase)

proc drawFlashEffect(game: Game) =
  if game.flashTimer <= 0: return
  let alpha = uint8(min(game.flashTimer / FlashDuration * 80, 80))
  let flashCol = case game.screen
    of scrDrillCorrect, scrWorkflowStepDone: Color(r: 0, g: 230, b: 64, a: alpha)
    of scrDrillWrong: Color(r: 255, g: 50, b: 50, a: alpha)
    of scrDrillShowAnswer: Color(r: 255, g: 140, b: 50, a: alpha)
    of scrPairFeedback:
      if game.lastPairChoice == game.currentPairQ().correctChoice:
        Color(r: 0, g: 230, b: 64, a: alpha)
      else:
        Color(r: 255, g: 50, b: 50, a: alpha)
    else: Color(r: 0, g: 0, b: 0, a: 0)
  drawRectangle(0'i32, 0'i32, ScreenW, ScreenH, flashCol)

proc drawBottomPanel(game: Game, description, inputBuf, hint: string, progress: string = "") =
  drawRectangle(0'i32, int32(BottomY), ScreenW, BottomH, colSurface0)

  if progress.len > 0:
    drawText(progress, 20'i32, int32(BottomY + 6), 18'i32, colSubtext)

  # Description — large and bold
  drawText(description, 20'i32, int32(BottomY + 30), 26'i32, colText)

  # Input — prominent
  let bufLabel = "Input: "
  let bufDisplay = if inputBuf.len > 0: inputBuf else: "_"
  drawText(bufLabel, 20'i32, int32(BottomY + 66), 22'i32, colSubtext)
  let blw = measureText(bufLabel, 22)
  drawText(bufDisplay, int32(20 + blw + 4), int32(BottomY + 66), 22'i32, colXpBar)

  # Hint — right-aligned
  if hint.len > 0:
    let hintText = "Hint: Press " & hint
    let hw = measureText(hintText, 18)
    drawText(hintText, int32(ScreenW - hw - 20), int32(BottomY + 68), 18'i32, colOverlay)

proc drawFeedbackOverlay(typed, correct, mnemonic: string) =
  ## 2-second feedback panel showing what you typed vs correct + mnemonic
  let panelW: int32 = 500
  let panelH: int32 = 120
  let px = (ScreenW - panelW) div 2
  let py = (ScreenH - panelH) div 2

  drawRectangleRounded(
    Rectangle(x: float32(px), y: float32(py), width: float32(panelW), height: float32(panelH)),
    0.1, 4, Color(r: 18, g: 18, b: 28, a: 245))
  drawRectangleRoundedLines(
    Rectangle(x: float32(px), y: float32(py), width: float32(panelW), height: float32(panelH)),
    0.1, 4, 2.0, colRed)

  let typedText = "You typed: " & (if typed.len > 0: typed else: "(nothing)")
  drawText(typedText, int32(px + 20), int32(py + 15), 18'i32, colRed)

  let correctText = "Correct: " & correct
  drawText(correctText, int32(px + 20), int32(py + 45), 20'i32, colGreen)

  drawText(mnemonic, int32(px + 20), int32(py + 80), 16'i32, colYellow)

# ── Screen Drawing Procs ─────────────────────────────────────────────────────

proc drawHelp(game: Game) =
  clearBackground(colBase)

  let title = "How to Play"
  let tw = measureText(title, 36)
  drawText(title, int32((ScreenW - tw) div 2), 20'i32, 36'i32, colMauve)

  let sections = [
    ("CONTROLS", colGreen, @[
      "1-5          Select game mode from menu",
      "H or ?       Toggle this help screen",
      "Tab          Toggle WORD/CHAR view (in Drill & Workflow)",
      "ESC          Return to menu from any mode",
      "Type keys    Match the shortcut shown at bottom"
    ]),
    ("MODE 1: SKILL DRILL", colGreen, @[
      "Practice individual shortcuts one at a time.",
      "Spaced repetition + combo system for bonus XP.",
      "Wrong answers show mnemonic + retry sooner."
    ]),
    ("MODE 2: WORKFLOW SIMULATOR", colBlue, @[
      "Multi-step real SWE scenarios (2-5 steps each).",
      "Step bar tracks progress. ESC quits workflow."
    ]),
    ("MODE 3: PAIR SHOWDOWN", colMauve, @[
      "Binary choice for confused pairs (gd/gr, etc).",
      "Wrong answers re-test the opposite pair member."
    ]),
    ("MODE 4: SKILL TREE", colYellow, @[
      "Visual overview of all shortcuts across 4 tiers.",
      "Green=mastered(>80%), Red=struggling(<60%).",
      "Unlock tiers at 80% accuracy on previous tier."
    ]),
    ("MODE 5: CUSTOM PRACTICE", colTeal, @[
      "Choose specific shortcuts to practice.",
      "Filter by tier, select struggling shortcuts only.",
      "A=All  N=None  S=Struggling  F1-F4=Filter tier."
    ])
  ]

  var y = 65
  for s in sections:
    let (heading, col, lines) = s
    drawText(heading, 60'i32, int32(y), 18'i32, col)
    y += 26
    for line in lines:
      drawText(line, 80'i32, int32(y), 14'i32, colSubtext)
      y += 18
    y += 10

  let hint = "Press ESC, H, or ? to go back"
  let hw = measureText(hint, 16)
  drawText(hint, int32((ScreenW - hw) div 2), int32(ScreenH - 30), 16'i32, colOverlay)

proc drawMainMenu(game: Game) =
  clearBackground(colBase)

  let title = "LazyVim Trainer v3"
  let tw = measureText(title, 40)
  drawText(title, int32((ScreenW - tw) div 2), 30'i32, 40'i32, colMauve)

  let subtitle = "Adaptive Shortcut Training"
  let sw = measureText(subtitle, 18)
  drawText(subtitle, int32((ScreenW - sw) div 2), 78'i32, 18'i32, colSubtext)

  # 5 mode cards (3 rows: 2+2+1)
  let cardW = 400
  let cardH = 90
  let gap = 16
  let startX = (ScreenW - cardW * 2 - gap) div 2
  let startY = 130

  let modeNames = ["Skill Drill", "Workflow Simulator", "Pair Showdown", "Skill Tree", "Custom Practice"]
  let modeDescs = [
    "Atomic shortcut practice with spaced repetition",
    "Multi-step real SWE scenarios (2-5 steps)",
    "Forced binary choice for confused pairs",
    "Visual progression view with tier unlocks",
    "Choose specific shortcuts to practice"
  ]
  let modeColors = [colGreen, colBlue, colMauve, colYellow, colTeal]
  let modeKeys = ["1", "2", "3", "4", "5"]

  for i in 0..4:
    let col = i mod 2
    let row = i div 2
    let x = startX + col * (cardW + gap)
    let y = startY + row * (cardH + gap)

    drawRectangleRounded(
      Rectangle(x: float32(x), y: float32(y), width: float32(cardW), height: float32(cardH)),
      0.15, 4, colSurface0)

    drawRectangle(int32(x), int32(y), 8'i32, int32(cardH), modeColors[i])

    # Number badge
    drawRectangleRounded(
      Rectangle(x: float32(x + 20), y: float32(y + 10), width: 32, height: 32),
      0.5, 4, modeColors[i])
    let nw = measureText(modeKeys[i], 20)
    drawText(modeKeys[i], int32(x + 20 + (32 - nw) div 2), int32(y + 16), 20'i32, colBase)

    drawText(modeNames[i], int32(x + 66), int32(y + 12), 22'i32, colText)
    drawText(modeDescs[i], int32(x + 66), int32(y + 40), 14'i32, colSubtext)

    # Tier progress / stats
    if i == 0:
      let drillInfo = "Queue: " & $game.drillQueue.len & " drills"
      drawText(drillInfo, int32(x + 66), int32(y + 64), 13'i32, colOverlay)
    elif i == 1:
      let wfInfo = $game.workflows.len & " scenarios"
      drawText(wfInfo, int32(x + 66), int32(y + 64), 13'i32, colOverlay)
    elif i == 2:
      let pairInfo = $game.pairQuestions.len & " questions"
      drawText(pairInfo, int32(x + 66), int32(y + 64), 13'i32, colOverlay)
    elif i == 3:
      var unlockedCount = 0
      for t in 0..3:
        if game.tierUnlocked[t]: unlockedCount += 1
      let treeInfo = $unlockedCount & "/4 tiers unlocked"
      drawText(treeInfo, int32(x + 66), int32(y + 64), 13'i32, colOverlay)
    elif i == 4:
      let practiceInfo = $game.drills.len & " shortcuts available"
      drawText(practiceInfo, int32(x + 66), int32(y + 64), 13'i32, colOverlay)

    let keyHint = "[ " & modeKeys[i] & " ]"
    let khw = measureText(keyHint, 16)
    drawText(keyHint, int32(x + cardW - khw - 16), int32(y + 36), 16'i32, colOverlay)

  # Score display at bottom
  let scoreText = "Total Score: " & $game.score
  let stw = measureText(scoreText, 22)
  drawText(scoreText, int32((ScreenW - stw) div 2), int32(ScreenH - 55), 22'i32, colYellow)

  let helpHint = "Press H or ? for help  |  ESC returns to menu from any mode"
  let ehw = measureText(helpHint, 14)
  drawText(helpHint, int32((ScreenW - ehw) div 2), int32(ScreenH - 28), 14'i32, colOverlay)

proc drawDrillScreen(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  let drill = game.currentDrill()
  if game.viewMode == vmChar:
    game.drawCharGrid(drill.grid, drill.cursorRow, drill.cursorCol, drill.targetRow, drill.targetCol)
  else:
    game.drawGrid(drill.grid, drill.cursorRow, drill.cursorCol, drill.targetRow, drill.targetCol)

  # View mode badge (word view)
  if game.viewMode == vmWord:
    let modeLabel = "WORD VIEW (Tab=toggle)"
    let mlw = measureText(modeLabel, 12)
    drawRectangleRounded(
      Rectangle(x: float32(GridX + GridW - mlw - 16), y: float32(GridY + GridH - 22), width: float32(mlw + 12), height: 18),
      0.5, 4, colOverlay)
    drawText(modeLabel, int32(GridX + GridW - mlw - 10), int32(GridY + GridH - 20), 12'i32, colBase)

  # VNode-based margins (scope, tier, mnemonic / session stats, streak, accuracy)
  game.drawMargins()

  let progress = "Drill [" & $(game.drillIdx + 1) & "/" & $game.drillQueue.len & "]"
  game.drawBottomPanel(drill.description, game.inputBuffer, drill.hint, progress)

  game.drawFlashEffect()

  # Feedback overlay for wrong answers
  if game.screen == scrDrillWrong and game.feedbackTimer > 0:
    drawFeedbackOverlay(game.feedbackTyped, game.feedbackCorrect, game.feedbackMnemonic)

proc drawDrillComplete(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  drawRectangle(0'i32, 0'i32, ScreenW, ScreenH, Color(r: 0, g: 0, b: 0, a: 100))

  let title = "Drill Session Complete!"
  let tw = measureText(title, 36)
  drawText(title, int32((ScreenW - tw) div 2), 250'i32, 36'i32, colGreen)

  let scoreText = "Score: " & $game.score
  let sw = measureText(scoreText, 28)
  drawText(scoreText, int32((ScreenW - sw) div 2), 310'i32, 28'i32, colYellow)

  # Show accuracy stats
  var totalAttempts = 0
  var totalCorrect = 0
  for s in game.drillStats:
    totalAttempts += s.totalAttempts
    totalCorrect += s.correctCount
  let accPct = if totalAttempts > 0: totalCorrect * 100 div totalAttempts else: 0
  let accText = "Overall Accuracy: " & $accPct & "%"
  let aw = measureText(accText, 22)
  drawText(accText, int32((ScreenW - aw) div 2), 360'i32, 22'i32, colSubtext)

  let hint = "Press ENTER or ESC to return to menu"
  let hw = measureText(hint, 18)
  drawText(hint, int32((ScreenW - hw) div 2), 420'i32, 18'i32, colOverlay)

proc drawWorkflowScreen(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  let wf = game.workflows[game.currentWorkflow]
  let step = game.currentWorkflowStep()

  if game.viewMode == vmChar:
    game.drawCharGrid(wf.grid, step.cursorRow, step.cursorCol, step.targetRow, step.targetCol)
  else:
    game.drawGrid(wf.grid, step.cursorRow, step.cursorCol, step.targetRow, step.targetCol)

  # Step indicator bar above grid
  let barY = GridY - 3
  let stepW = min(80, (GridW - 20) div max(wf.steps.len, 1))
  let barStartX = GridX + (GridW - stepW * wf.steps.len) div 2

  for i in 0..<wf.steps.len:
    let sx = barStartX + i * stepW
    let stepLabel = if i < game.stepsCompleted.len and game.stepsCompleted[i]: "[OK]"
                    elif i == game.currentStep: "[>>]"
                    else: "[  ]"
    let stepShort = wf.steps[i].shortcut
    let labelCol = if i < game.stepsCompleted.len and game.stepsCompleted[i]: colGreen
                   elif i == game.currentStep: colYellow
                   else: colOverlay
    drawText(stepLabel, int32(sx), int32(barY - 35), 14'i32, labelCol)
    let ssw = measureText(stepShort, 12)
    drawText(stepShort, int32(sx + (stepW - ssw) div 2 - 5), int32(barY - 18), 12'i32, labelCol)

  let progress = wf.name & " [Step " & $(game.currentStep + 1) & "/" & $wf.steps.len & "]"
  game.drawBottomPanel(step.instruction, game.inputBuffer, step.shortcut, progress)

  game.drawFlashEffect()

proc drawWorkflowComplete(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  drawRectangle(0'i32, 0'i32, ScreenW, ScreenH, Color(r: 0, g: 0, b: 0, a: 100))

  let wf = game.workflows[game.currentWorkflow]
  let title = wf.name & " Complete!"
  let tw = measureText(title, 32)
  drawText(title, int32((ScreenW - tw) div 2), 280'i32, 32'i32, colGreen)

  let hint = "ENTER = next workflow | ESC = menu"
  let hw = measureText(hint, 18)
  drawText(hint, int32((ScreenW - hw) div 2), 350'i32, 18'i32, colSubtext)

proc drawPairScreen(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  let q = game.currentPairQ()

  # Scenario question
  let progress = "Pair [" & $(game.pairIdx + 1) & "/" & $game.pairQueue.len & "]"
  drawText(progress, 20'i32, 70'i32, 16'i32, colSubtext)

  # Question text (centered, wrapped manually)
  let qText = q.scenario
  let qtw = measureText(qText, 24)
  if qtw < ScreenW - 40:
    drawText(qText, int32((ScreenW - qtw) div 2), 110'i32, 24'i32, colText)
  else:
    drawText(qText, 30'i32, 110'i32, 20'i32, colText)

  # Two large choice cards
  let cardW: int32 = 380
  let cardH: int32 = 200
  let gap: int32 = 40
  let totalW = cardW * 2 + gap
  let startX = (ScreenW - totalW) div 2
  let cardY: int32 = 180

  # Card A
  drawRectangleRounded(
    Rectangle(x: float32(startX), y: float32(cardY), width: float32(cardW), height: float32(cardH)),
    0.1, 4, colSurface0)
  drawRectangleRoundedLines(
    Rectangle(x: float32(startX), y: float32(cardY), width: float32(cardW), height: float32(cardH)),
    0.1, 4, 2.0, colBlue)

  let labelA = "A"
  drawRectangleRounded(
    Rectangle(x: float32(startX + 15), y: float32(cardY + 15), width: 40, height: 40),
    0.5, 4, colBlue)
  let law = measureText(labelA, 26)
  drawText(labelA, int32(startX + 15 + (40 - law) div 2), int32(cardY + 22), 26'i32, colBase)

  let choiceAw = measureText(q.choiceA, 32)
  drawText(q.choiceA, int32(startX + (cardW - choiceAw) div 2), int32(cardY + 80), 32'i32, colBlue)

  let exA = q.explanationA
  let exAw = measureText(exA, 14)
  drawText(exA, int32(startX + (cardW - min(exAw, cardW - 20)) div 2), int32(cardY + 140), 14'i32, colSubtext)

  # Card B
  let bx = startX + cardW + gap
  drawRectangleRounded(
    Rectangle(x: float32(bx), y: float32(cardY), width: float32(cardW), height: float32(cardH)),
    0.1, 4, colSurface0)
  drawRectangleRoundedLines(
    Rectangle(x: float32(bx), y: float32(cardY), width: float32(cardW), height: float32(cardH)),
    0.1, 4, 2.0, colMauve)

  let labelB = "B"
  drawRectangleRounded(
    Rectangle(x: float32(bx + 15), y: float32(cardY + 15), width: 40, height: 40),
    0.5, 4, colMauve)
  let lbw = measureText(labelB, 26)
  drawText(labelB, int32(bx + 15 + (40 - lbw) div 2), int32(cardY + 22), 26'i32, colBase)

  let choiceBw = measureText(q.choiceB, 32)
  drawText(q.choiceB, int32(bx + (cardW - choiceBw) div 2), int32(cardY + 80), 32'i32, colMauve)

  let exB = q.explanationB
  let exBw = measureText(exB, 14)
  drawText(exB, int32(bx + (cardW - min(exBw, cardW - 20)) div 2), int32(cardY + 140), 14'i32, colSubtext)

  # Instruction
  let pressHint = "Press A or B to choose"
  let phw = measureText(pressHint, 20)
  drawText(pressHint, int32((ScreenW - phw) div 2), int32(cardY + cardH + 30), 20'i32, colOverlay)

proc drawPairFeedback(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  let q = game.currentPairQ()
  let correct = game.lastPairChoice == q.correctChoice

  let resultText = if correct: "Correct!" else: "Wrong!"
  let resultCol = if correct: colGreen else: colRed
  let rtw = measureText(resultText, 40)
  drawText(resultText, int32((ScreenW - rtw) div 2), 100'i32, 40'i32, resultCol)

  # Show scenario
  drawText(q.scenario, 40'i32, 160'i32, 18'i32, colText)

  # Show both explanations
  let correctLetter = $q.correctChoice
  let correctLabel = if q.correctChoice == 'A': q.choiceA else: q.choiceB
  let ansText = "Answer: " & correctLetter & " — " & correctLabel
  let atw = measureText(ansText, 22)
  drawText(ansText, int32((ScreenW - atw) div 2), 220'i32, 22'i32, colGreen)

  drawText("A: " & q.choiceA & " — " & q.explanationA, 40'i32, 280'i32, 16'i32, colSubtext)
  drawText("B: " & q.choiceB & " — " & q.explanationB, 40'i32, 310'i32, 16'i32, colSubtext)

  # Mnemonic
  let mnText = "Remember: " & q.mnemonic
  drawText(mnText, 40'i32, 370'i32, 18'i32, colYellow)

  game.drawFlashEffect()

proc drawPairComplete(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  drawRectangle(0'i32, 0'i32, ScreenW, ScreenH, Color(r: 0, g: 0, b: 0, a: 100))

  let title = "Pair Showdown Complete!"
  let tw = measureText(title, 36)
  drawText(title, int32((ScreenW - tw) div 2), 260'i32, 36'i32, colMauve)

  # Show pair group accuracies
  var y = 320
  for pm in game.pairMastery:
    if pm.totalAttempts > 0:
      let acc = pm.correctCount * 100 div max(pm.totalAttempts, 1)
      let pText = pm.pairGroup & ": " & $acc & "% (" & $pm.correctCount & "/" & $pm.totalAttempts & ")"
      let col = if acc >= 80: colGreen elif acc >= 50: colYellow else: colRed
      drawText(pText, 300'i32, int32(y), 18'i32, col)
      y += 28

  let hint = "Press ENTER or ESC to return"
  let hw = measureText(hint, 18)
  drawText(hint, int32((ScreenW - hw) div 2), int32(y + 30), 18'i32, colOverlay)

proc drawSkillTree(game: Game) =
  clearBackground(colBase)
  game.drawTopBar()

  let title = "Skill Tree"
  let tw = measureText(title, 32)
  drawText(title, int32((ScreenW - tw) div 2), 70'i32, 32'i32, colText)

  # 4 tier rows
  let tierNames = [tierLabel(tierFundamentals), tierLabel(tierPowerUser), tierLabel(tierLazyVim), tierLabel(tierWorkflowMaster)]
  let rowH = 130
  let startY = 120

  for t in 0..3:
    let y = startY + t * rowH
    let unlocked = game.tierUnlocked[t]
    let bgCol = if unlocked: colSurface0 else: Color(r: colSurface0.r, g: colSurface0.g, b: colSurface0.b, a: 100)

    drawRectangleRounded(
      Rectangle(x: 20, y: float32(y), width: float32(ScreenW - 40), height: float32(rowH - 10)),
      0.05, 4, bgCol)

    # Tier label
    let tCol = tierColor(SkillTier(t))
    let labelCol = if unlocked: tCol else: colOverlay
    drawText(tierNames[t], 35'i32, int32(y + 8), 20'i32, labelCol)

    # Accuracy
    let accPct = int(game.tierAccuracy[t] * 100)
    let accText = $accPct & "%"
    let accW = measureText(accText, 18)
    drawText(accText, int32(ScreenW - accW - 45), int32(y + 8), 18'i32,
      if accPct >= 80: colGreen elif accPct >= 50: colYellow else: colRed)

    if not unlocked:
      let lockText = "LOCKED (need 80% on previous tier)"
      drawText(lockText, 35'i32, int32(y + 50), 16'i32, colOverlay)
      continue

    # Shortcut node badges
    var nodeX = 35
    let nodeY = y + 38
    for node in game.skillNodes:
      if ord(node.tier) == t:
        let nodeCol = if node.mastered: colGreen
                      elif node.struggling: colRed
                      else: colSurface2
        let labelW = measureText(node.shortcut, 13) + 12
        drawRectangleRounded(
          Rectangle(x: float32(nodeX), y: float32(nodeY), width: float32(labelW), height: 24),
          0.4, 4, nodeCol)
        let textCol = if node.mastered or node.struggling: colBase else: colText
        drawText(node.shortcut, int32(nodeX + 6), int32(nodeY + 5), 13'i32, textCol)
        nodeX += labelW + 6
        if nodeX > ScreenW - 60:
          break  # overflow protection

  let hint = "ESC = back to menu | Green = mastered | Red = struggling"
  let hw = measureText(hint, 14)
  drawText(hint, int32((ScreenW - hw) div 2), int32(ScreenH - 30), 14'i32, colOverlay)

# ── On-Screen Special Key Bar (Touch) ─────────────────────────────────────────

type SpecialKeyBtn = object
  label: string
  width: int
  key: KeyboardKey
  isToggle: bool  # true for Ctrl (toggle mode)

let specialKeys = [
  SpecialKeyBtn(label: "ESC", width: 80, key: KeyboardKey.Escape, isToggle: false),
  SpecialKeyBtn(label: "TAB", width: 80, key: KeyboardKey.Tab, isToggle: false),
  SpecialKeyBtn(label: "CTRL", width: 80, key: KeyboardKey.LeftControl, isToggle: true),
  SpecialKeyBtn(label: "SPACE", width: 160, key: KeyboardKey.Space, isToggle: false),
  SpecialKeyBtn(label: "ENTER", width: 80, key: KeyboardKey.Enter, isToggle: false),
  SpecialKeyBtn(label: "DEL", width: 80, key: KeyboardKey.Backspace, isToggle: false),
]

proc updateSpecialKeyBar() =
  if not isTouchDevice: return
  if not isMouseButtonPressed(MouseButton.Left): return

  let pos = getMousePosition()
  let barY = float32(ScreenH - KeyBarH)
  if pos.y < barY: return  # click is above the bar

  # Calculate total width and starting X (centered)
  var totalW = 0
  let btnGap = 8
  for btn in specialKeys:
    totalW += btn.width + btnGap
  totalW -= btnGap  # no trailing gap
  var x = float32((ScreenW - totalW) div 2)

  for btn in specialKeys:
    let btnRect = Rectangle(x: x, y: barY + 4, width: float32(btn.width), height: float32(KeyBarH - 8))
    if checkCollisionPointRec(pos, btnRect):
      if btn.isToggle:
        ctrlModActive = not ctrlModActive
      else:
        pendingSpecialKey = btn.key
        # Auto-clear Ctrl after non-Ctrl key press
        if ctrlModActive:
          ctrlModActive = false
      return
    x += float32(btn.width + btnGap)

proc drawSpecialKeyBar() =
  if not isTouchDevice: return

  let barY = float32(ScreenH - KeyBarH)
  drawRectangle(0'i32, int32(barY), ScreenW, KeyBarH, Color(r: 20, g: 22, b: 36, a: 240))

  var totalW = 0
  let btnGap = 8
  for btn in specialKeys:
    totalW += btn.width + btnGap
  totalW -= btnGap
  var x = float32((ScreenW - totalW) div 2)

  for btn in specialKeys:
    let btnH = float32(KeyBarH - 8)
    let btnY = barY + 4
    var bgCol = colSurface1
    var textCol = colText
    if btn.isToggle and ctrlModActive:
      bgCol = colMauve
      textCol = colBase
    drawRectangleRounded(
      Rectangle(x: x, y: btnY, width: float32(btn.width), height: btnH),
      0.3, 4, bgCol)
    let tw = measureText(btn.label, 18)
    drawText(btn.label, int32(x + float32((btn.width - tw) div 2)), int32(btnY + (btnH - 18) / 2), 18'i32, textCol)
    x += float32(btn.width + btnGap)

# ── VNode View Functions ─────────────────────────────────────────────────────

proc viewLeftMargin(game: Game): VNode =
  ## Left margin: scope badge, tier indicator, mnemonic during drills
  var items: seq[VNode] = @[]

  case game.screen
  of scrDrillPlaying, scrDrillCorrect, scrDrillWrong, scrDrillShowAnswer, scrDrillFeedback:
    let drill = game.currentDrill()
    # Scope badge
    let scopeCol = scopeColor(drill.scope)
    items.add vtext(scopeLabel(drill.scope), 12, colBase)
      .withPaddingXY(8, 3).withBg(scopeCol).withCornerRadius(0.4)
    items.add vspacer(h = 8)
    # Tier indicator
    let tCol = tierColor(drill.tier)
    items.add vtext(tierLabel(drill.tier), 11, tCol)
    items.add vspacer(h = 12)
    # Mnemonic
    items.add vtext("MEMO", 10, colOverlay)
    items.add vspacer(h = 4)
    let memo = drill.mnemonic
    if memo.len <= 18:
      items.add vtext(memo, 11, colSubtext)
    else:
      items.add vtext(memo[0..min(17, memo.high)], 11, colSubtext)
      if memo.len > 18:
        items.add vtext(memo[18..min(35, memo.high)], 11, colSubtext)
  else:
    items.add vspacer(h = 10)

  if items.len == 0:
    return vspacer(w = 160, h = 10)

  result = vboxGap(2, items[0])
  for i in 1..<items.len:
    result.children.add items[i]
  result = result.withPadding(8).withMinSize(160, 200)

proc viewRightMargin(game: Game): VNode =
  ## Right margin: session stats, streak, accuracy
  var items: seq[VNode] = @[]

  # Session time
  let elapsed = int(epochTime() - game.sessionStart)
  let mins = elapsed div 60
  let secs = elapsed mod 60
  items.add vtext("SESSION", 10, colOverlay)
  items.add vtext($mins & "m " & $secs & "s", 14, colSubtext)
  items.add vspacer(h = 10)

  # Streak
  items.add vtext("STREAK", 10, colOverlay)
  var maxStreak = 0
  for s in game.drillStats:
    maxStreak = max(maxStreak, s.bestStreak)
  items.add vtext($maxStreak, 18, colGreen)
  items.add vspacer(h = 10)

  # Overall accuracy
  var totalAttempts = 0
  var totalCorrect = 0
  for s in game.drillStats:
    totalAttempts += s.totalAttempts
    totalCorrect += s.correctCount
  let accPct = if totalAttempts > 0: totalCorrect * 100 div totalAttempts else: 0
  items.add vtext("ACCURACY", 10, colOverlay)
  let accCol = if accPct >= 80: colGreen elif accPct >= 50: colYellow else: colRed
  items.add vtext($accPct & "%", 18, accCol)

  # Combo chain
  if game.comboActive:
    items.add vspacer(h = 10)
    items.add vtext("COMBO", 10, colOverlay)
    items.add vtext("x" & $game.comboCount, 22, colPeach)

  result = vboxGap(2, items[0])
  for i in 1..<items.len:
    result.children.add items[i]
  result = result.withPadding(8).withMinSize(160, 200)

proc drawMargins(game: Game) =
  ## Render left and right margin VNode panels during drill/workflow screens
  case game.screen
  of scrDrillPlaying, scrDrillCorrect, scrDrillWrong, scrDrillShowAnswer, scrDrillFeedback:
    # Left margin
    let leftTree = viewLeftMargin(game)
    measure(leftTree, 170, float32(GridH))
    place(leftTree, 0, float32(GridY + 20), 170, float32(GridH))
    render(leftTree)
    # Right margin
    let rightTree = viewRightMargin(game)
    measure(rightTree, 170, float32(GridH))
    place(rightTree, float32(ScreenW - 170), float32(GridY + 20), 170, float32(GridH))
    render(rightTree)
  else:
    discard

# ── Event Collection ─────────────────────────────────────────────────────────

proc collectEvents(): seq[Event] =
  ## Bridge raylib input → Event ADT (for future pure-reducer architecture)
  result = @[]
  result.add Event(kind: evTick, dt: getFrameTime())

  if isKeyPressed(KeyboardKey.Escape):
    result.add Event(kind: evEscape)
  if isKeyPressed(KeyboardKey.Tab):
    result.add Event(kind: evTabToggle)

  # Menu selection keys
  let menuKeys = [KeyboardKey.One, KeyboardKey.Two, KeyboardKey.Three,
                  KeyboardKey.Four, KeyboardKey.Five]
  for i in 0..4:
    if isKeyPressed(menuKeys[i]):
      result.add Event(kind: evMenuSelect, menuIdx: i)

  # Mouse clicks
  if isMouseButtonPressed(MouseButton.Left):
    let pos = getMousePosition()
    result.add Event(kind: evMouseClick, mx: pos.x, my: pos.y)

  # Character input
  var ch = getCharPressed()
  while ch != 0:
    result.add Event(kind: evCharInput, ch: chr(ch))
    ch = getCharPressed()

  # Key presses (for drill input, etc.)
  var key = getKeyPressed()
  while key != KeyboardKey.Null:
    result.add Event(kind: evKeyPress, key: key)
    key = getKeyPressed()

# ── Main ──────────────────────────────────────────────────────────────────────

# Module-level game state (required for Emscripten callback)
var game: Game

proc updateDrawFrame() {.cdecl.} =
  # Global timers
  if game.levelUpTimer > 0:
    game.levelUpTimer -= getFrameTime()

  # Process special key bar touches before mode updates
  updateSpecialKeyBar()

  # Collect events for future use (currently stored but not consumed by reducers)
  # let events = collectEvents()
  # Future: for ev in events: game = gameReducer(game, ev)

  # ── Update ──
  case game.screen
  of scrMainMenu: game.updateMainMenu()
  of scrHelp: game.updateHelp()
  of scrSkillTree: game.updateSkillTree()
  of scrPracticeSelect: game.updatePracticeSelect()
  of scrDrillPlaying: game.updateDrillPlaying()
  of scrDrillCorrect: game.updateDrillCorrect()
  of scrDrillWrong: game.updateDrillWrong()
  of scrDrillShowAnswer: game.updateDrillWrong()
  of scrDrillFeedback: game.updateDrillWrong()
  of scrDrillComplete: game.updateDrillComplete()
  of scrWorkflowPlaying: game.updateWorkflowPlaying()
  of scrWorkflowStepDone: game.updateWorkflowStepDone()
  of scrWorkflowComplete: game.updateWorkflowComplete()
  of scrPairPlaying: game.updatePairPlaying()
  of scrPairFeedback: game.updatePairFeedback()
  of scrPairComplete: game.updatePairComplete()

  # ── Draw ──
  beginDrawing()

  case game.screen
  of scrMainMenu: game.drawMainMenu()
  of scrHelp: game.drawHelp()
  of scrSkillTree: game.drawSkillTree()
  of scrPracticeSelect: game.drawPracticeSelect()
  of scrDrillPlaying, scrDrillCorrect, scrDrillWrong,
     scrDrillShowAnswer, scrDrillFeedback: game.drawDrillScreen()
  of scrDrillComplete: game.drawDrillComplete()
  of scrWorkflowPlaying, scrWorkflowStepDone: game.drawWorkflowScreen()
  of scrWorkflowComplete: game.drawWorkflowComplete()
  of scrPairPlaying: game.drawPairScreen()
  of scrPairFeedback: game.drawPairFeedback()
  of scrPairComplete: game.drawPairComplete()

  # Draw special key bar on top of everything (touch devices only)
  drawSpecialKeyBar()

  endDrawing()

proc main() =
  game = Game(
    screen: scrMainMenu,
    score: 0,
    comboCount: 0,
    comboActive: false,
    drills: initDrills(),
    drillQueue: @[],
    drillIdx: 0,
    workflows: initWorkflows(),
    currentWorkflow: 0,
    currentStep: 0,
    stepsCompleted: @[],
    pairQuestions: initPairQuestions(),
    pairQueue: @[],
    pairIdx: 0,
    pairMastery: initPairMastery(),
    lastPairChoice: '\0',
    viewMode: vmWord,
    xp: 0,
    level: 1,
    levelUpTimer: 0.0,
    inputBuffer: "",
    inputTimer: 0.0,
    flashTimer: 0.0,
    autoAdvTimer: 0.0,
    feedbackTimer: 0.0,
    feedbackTyped: "",
    feedbackCorrect: "",
    feedbackMnemonic: "",
    sessionStart: epochTime(),
    practiceSelected: @[],
    practiceTierFilter: -1,
    practiceScrollY: 0,
    practiceMode: false,
    rng: initRand(42),
    cachedDrillIdx: -1
  )

  game.drillStats = initStats(game.drills.len)
  game.skillNodes = initSkillNodes(game.drills)
  game.tierUnlocked = [true, false, false, false]
  game.updateTierAccuracy()
  game.buildDrillQueue(game.sessionTime)

  setConfigFlags(flags(ConfigFlags.Msaa4xHint))
  initWindow(ScreenW, ScreenH, "LazyVim Trainer v3")
  setExitKey(KeyboardKey.Null)

  when defined(emscripten):
    {.emit: """`isTouchDevice` = EM_ASM_INT({ return window.isTouchDevice ? 1 : 0; });""".}
    emscriptenSetMainLoop(updateDrawFrame, 0, 1)
  else:
    setTargetFps(60)
    while not windowShouldClose():
      updateDrawFrame()

  closeWindow()

main()
