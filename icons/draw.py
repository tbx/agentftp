# The logo: a folder drawn in one go with a pen, with a dot inside. Usage: python3 icons/draw.py
# Writes the drawings for all uses and Sources/FTPApp/MarkDrawing.swift, so the app draws the same lines.
import math, os
here = os.path.dirname(os.path.abspath(__file__))
# Down the left side, round the folder, and a little past the beginning. Slightly crooked on purpose.
start = (245, 362)
curves = [((246, 470), (259, 588), (261, 688)), ((263, 731), (283, 749), (324, 746)), ((446, 738), (588, 753), (708, 742)),
          ((750, 738), (766, 717), (764, 676)), ((771, 588), (757, 498), (765, 404)), ((766, 364), (747, 345), (706, 349)),
          ((642, 343), (584, 355), (527, 350)), ((502, 348), (490, 330), (474, 311)), ((459, 292), (446, 285), (420, 287)),
          ((382, 281), (350, 291), (312, 287)), ((276, 285), (260, 305), (265, 346)), ((268, 380), (267, 410), (280, 446))]
def line():
    p, out = start, []
    for a, b, c in curves:
        for i in range(24):
            t = i / 24; u = 1 - t
            out.append(tuple(u**3*p[k] + 3*u*u*t*a[k] + 3*u*t*t*b[k] + t**3*c[k] for k in (0, 1)))
        p = c
    return out + [p]
def shape(width, dot):
    pts = line(); n = len(pts); left, right = [], []
    for i, (x, y) in enumerate(pts):
        (ax, ay), (bx, by) = pts[max(i-1, 0)], pts[min(i+1, n-1)]
        l = math.hypot(bx-ax, by-ay); nx, ny = -(by-ay)/l, (bx-ax)/l
        s = i / (n-1)
        press = 1 + 0.13*math.sin(s*17+0.6) + 0.07*math.sin(s*41+2) # the pen presses harder and softer
        taper = min(1, 0.45 + s*14, 0.35 + (1-s)*11)
        w = width/2*press*taper
        left.append((x+nx*w, y+ny*w)); right.append((x-nx*w, y-ny*w))
    def cap(p, q): return ((p[0]+q[0])/2, (p[1]+q[1])/2)
    ring = left[::3] + [left[-1]] + right[::-3] + [right[0]]
    blob = [(516+dot*(1+0.05*math.sin(2*a+0.7)+0.03*math.sin(3*a))*math.cos(a), 546+dot*(0.97+0.04*math.sin(2*a+2))*math.sin(a)) for a in (i*math.pi/10 for i in range(20))]
    return ring, blob
def d(points): # smooth closed line through the points
    n = len(points); mid = [((points[i][0]+points[(i+1) % n][0])/2, (points[i][1]+points[(i+1) % n][1])/2) for i in range(n)]
    return f"M{mid[-1][0]:.1f},{mid[-1][1]:.1f}" + "".join(f"Q{points[i][0]:.1f},{points[i][1]:.1f} {mid[i][0]:.1f},{mid[i][1]:.1f}" for i in range(n)) + "Z"
plate = '<defs><linearGradient id="p" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#18a344"/><stop offset="1" stop-color="#0f7f32"/></linearGradient></defs><rect x="100" y="100" width="824" height="824" rx="186" fill="url(#p)"/>'
def svg(name, inner, box="0 0 1024 1024", size=(1024, 1024)):
    open(f"{here}/{name}.svg", "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{size[0]}" height="{size[1]}" viewBox="{box}">{inner}</svg>')
fine, small = shape(19, 33), shape(42, 50)
def both(s, color): return f'<path fill="{color}" d="{d(s[0])}"/><path fill="{color}" d="{d(s[1])}"/>'
svg("icon", plate + both(fine, "#fff")); svg("icon-klein", plate + both(small, "#fff"))
for name, s in (("logo", fine), ("logo-klein", small)): svg(name, both(s, "#12923a"), "220 250 584 526", (584, 526))
def swift(s): return ",\n        ".join("[" + ", ".join(f"({x:.0f}, {y:.0f})" for x, y in p) + "]" for p in s)
open(f"{here}/../Sources/FTPApp/MarkDrawing.swift", "w").write(f"""// Made by icons/draw.py. Change the drawing there.
enum MarkDrawing {{
    typealias Lines = [[(Double, Double)]]
    static let fine: Lines = [
        {swift(fine)},
    ]
    /// Stronger, for small sizes.
    static let small: Lines = [
        {swift(small)},
    ]
}}
""")
