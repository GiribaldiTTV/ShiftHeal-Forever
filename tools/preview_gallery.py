"""Self-contained, keyboard-navigable gallery for offline SVG evidence."""
from base64 import b64encode
from html import escape

# The visible label, accessible summary, and full control text are separate.
SCREENS = {
    "first": ("First open", "An untouched character has no click assignments."),
    "clicks": ("Clicks", "Left click has a ranked healing spell. The other choices remain visible."),
    "mouse": ("Mouse 4 and 5", "Both side buttons have a draft assignment. Each uses a different rank of the same sample spell."),
    "cleanse": ("Cleanse", "A sample priest can use two learned dispels. The proposed clicks are still in the draft."),
    "cleansekey": ("Remap cleanse", "The primary dispel can use an unmodified click, a modifier or a side button."),
    "priority": ("Custom order", "Disease is first in this draft. The spells have stayed on their original buttons."),
    "auras": ("Auras", "Buffs and debuffs have separate filters. The sample labels stand in for aura icons."),
    "review": ("Review", "The review lists both mouse assignments and the change to live bars. Nothing has been applied."),
    "replace": ("Replace", "A confirmation shows the existing spell and the proposed replacement."),
    "ranks": ("Ranks", "In this separate example, both side buttons use Rank 1. The notice offers Rank 2 for both."),
    "bars": ("Bar size", "A sample party shows bar size, spacing and text alongside the controls."),
    "readouts": ("Readouts", "A raid grid shows the sample health fills and power strips."),
    "position": ("Position", "The controls show which groups get bars and where the bars appear."),
    "signals": ("Signals", "The sample rows show incoming healing, a raid debuff and high threat."),
    "practice": ("Practice", "A sample click displays the spell and recipient without casting."),
    "status": ("Status", "The saved setup appears beside tips for assignments and combat."),
}

STYLE = """
* { box-sizing:border-box }
body { margin:0; background:#0d131b; color:#eef3fb; font:16px/1.45 "Segoe UI",Arial,sans-serif }
main { margin:auto; max-width:1328px; padding:12px 24px; display:grid;
       grid-template-columns:minmax(0,1fr) auto auto; align-items:start }
h1 { font-size:1.3rem; margin:0 }
header { margin-bottom:.5rem; margin-right:1rem }
header p { margin:.35rem 0; color:#c8d3e1 }
fieldset { padding:0; margin:0; border:0; min-width:0; grid-column:1/-1 }
legend { padding:0; margin-bottom:.5rem; font-weight:600 }
label,summary { cursor:pointer }
input[type=radio] { position:absolute; width:1px; height:1px; opacity:0 }
input[type=radio] + label {
    display:inline-block; background:#202d3e; padding:.5rem .85rem;
    margin:0 .26rem .4rem 0; border:1px solid transparent; border-radius:.35rem;
}
input[type=radio]:checked + label { color:#091e1e; background:#68eac4; text-decoration:underline;
                                   text-underline-offset:3px }
input:focus-visible + label, summary:focus-visible, .canvas:focus-visible {
    outline:3px solid #ffce80; outline-offset:2px;
}
#actual { margin:.25rem .5rem 0; accent-color:#68eac4; width:1.15rem; height:1.15rem }
figure { display:none; margin:0 }
.canvas { overflow:auto; margin:.35rem 0; border:1px solid #293a50; border-radius:.4rem }
img { display:block; width:100%; height:auto; max-height:max(28rem,calc(100vh - 11rem)); object-fit:contain }
#actual:checked ~ fieldset img { width:1280px; max-height:none; margin:auto }
figcaption { color:#c8d3e1 }
details { margin:.75rem 0; color:#d2e0ef }
summary { color:#82eacf }
li { white-space:pre-wrap }
@media (max-width:680px) {
    main { display:block; padding:12px }
    fieldset { margin-top:.75rem }
}
@media (forced-colors:active) {
    input[type=radio]:checked + label { border:3px solid Highlight; text-decoration:underline }
}
"""


def build(title, images, controls):
    """Return a single HTML file. Every picture comes from the actual capture."""
    if set(SCREENS) != set(images) or set(controls) != set(images):
        raise ValueError("gallery and captured scenes differ")
    buttons, panes, rules = [], [], []
    for index, (key, (caption, summary)) in enumerate(SCREENS.items()):
        data = b64encode(images[key]).decode("ascii")
        checked = " checked" if index == 0 else ""
        buttons.append(f'<input type="radio" name="screen" id="show-{key}" '
                       f'aria-controls="view-{key}"{checked}><label for="show-{key}">{caption}</label>')
        rules.append(f'#show-{key}:checked ~ #view-{key} {{ display:block }}')
        labels = "".join(f"<li>{escape(item)}</li>" for item in controls[key])
        panes.extend([
            f'<figure id="view-{key}">',
            f'<div class="canvas" tabindex="0" role="region" aria-label="{caption} preview">',
            f'<img width="1280" height="800" alt="{caption} settings, offline sample" '
            f'src="data:image/svg+xml;base64,{data}"></div>',
            f'<figcaption>{escape(summary)}</figcaption>',
            '<details><summary>Read the text in this view</summary>',
            f'<ul>{labels}</ul></details></figure>',
        ])
    html = [
        '<!doctype html><html lang="en"><head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        '<meta http-equiv="Content-Security-Policy" '
        'content="default-src \'none\'; img-src data:; style-src \'unsafe-inline\'; base-uri \'none\'">',
        f'<title>{escape(title)} · Offline settings preview</title>',
        '<style>', STYLE, *rules, '</style></head><body><main>',
        '<header>', f'<h1>{escape(title)} · Offline settings preview</h1>',
        '<p>Tab to the screen selector and use the arrow keys to switch views. '
        'The pictures won’t change your settings.</p></header>',
        '<input type="checkbox" id="actual"><label for="actual">Actual size</label>',
        '<fieldset><legend>Settings screens</legend>', *buttons, *panes,
        '</fieldset></main></body></html>', '',
    ]
    return "\n".join(html).encode("utf-8")
