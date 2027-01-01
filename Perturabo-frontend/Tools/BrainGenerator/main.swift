// Строит временную форму мозга и рисунок дорожек и сохраняет их в brain.bin.
// Запускается вручную (Tools/generate-brain.sh); приложение только читает готовый файл.
//
// Оси: -x лоб, +x затылок, +y вверх, +z к зрителю.
import Foundation
import simd

typealias V3 = SIMD3<Float>

struct RNG: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func f(_ a: Float = 0, _ b: Float = 1) -> Float { Float.random(in: a..<b, using: &self) }
}
var rng = RNG(s: 20270101)

// MARK: - Форма

func sat(_ x: Float) -> Float { min(max(x, 0), 1) }
func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = sat((x - a) / (b - a)); return t * t * (3 - 2 * t) }
func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k * 0.25
}
func ellipsoid(_ p: V3, _ c: V3, _ r: V3, tilt: Float = 0) -> Float {
    var q = p - c
    let cs = cos(tilt), sn = sin(tilt)
    q = V3(q.x * cs + q.y * sn, -q.x * sn + q.y * cs, q.z)
    let k0 = length(q / r), k1 = length(q / (r * r))
    return k1 < 1e-6 ? -min(r.x, r.y, r.z) : k0 * (k0 - 1) / k1
}
func capsule(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float {
    let ab = b - a, h = sat(dot(p - a, ab) / dot(ab, ab))
    return length(p - a - ab * h) - (ra + (rb - ra) * h)
}

func parts(_ p: V3) -> (cerebrum: Float, cerebellum: Float, stem: Float) {
    let q = V3(p.x, p.y, abs(p.z))
    var c = ellipsoid(q, V3(-0.44, 0.10, 0.25), V3(0.55, 0.47, 0.34), tilt: 0.25)
    c = smin(c, ellipsoid(q, V3(0.08, 0.24, 0.27), V3(0.68, 0.50, 0.37)), 0.22)
    c = smin(c, ellipsoid(q, V3(0.58, 0.04, 0.24), V3(0.44, 0.40, 0.31), tilt: -0.35), 0.20)
    let temporal = ellipsoid(q, V3(-0.10, -0.27, 0.36), V3(0.53, 0.205, 0.24), tilt: 0.16)
    c = smin(c, temporal, 0.035)
    let cb = ellipsoid(q, V3(0.58, -0.44, 0.17), V3(0.36, 0.235, 0.33), tilt: -0.12)
    let st = capsule(p, V3(0.22, -0.36, 0), V3(0.34, -0.86, 0), 0.13, 0.062)
    return (c, cb, st)
}
func baseSDF(_ p: V3) -> Float {
    let a = parts(p)
    return smin(smin(a.cerebrum, a.cerebellum, 0.02), a.stem, 0.05)
}

// Узкополосное случайное поле: его нулевые линии похожи на борозды.
struct Wave { var k: V3; var ph: Float }
func makeWaves(_ n: Int, _ k: Float) -> [Wave] {
    (0..<n).map { _ in
        let z = rng.f(-1, 1), a = rng.f(0, 2 * .pi), r = sqrt(1 - z * z)
        return Wave(k: V3(r * cos(a), r * sin(a), z) * k * rng.f(0.88, 1.12), ph: rng.f(0, 2 * .pi))
    }
}
let foldWaves = makeWaves(40, 23)
let warpX = makeWaves(6, 4), warpY = makeWaves(6, 4)
func field(_ w: [Wave], _ p: V3) -> Float {
    var s: Float = 0
    for a in w { s += cos(dot(a.k, p) + a.ph) }
    return s * sqrt(2 / Float(w.count))
}

/// 1 на дне борозды, 0 на гребне извилины.
func groove(_ p: V3) -> Float {
    let a = parts(p)
    let q = V3(p.x, p.y, abs(p.z))
    let w = q + V3(field(warpX, q), field(warpY, q), 0) * 0.025
    let f = field(foldWaves, w)
    let g = pow(1 - sat((sqrt(f * f + 0.012) - 0.11) / 1.15), 2.4)
    let folia = pow(0.5 + 0.5 * cos(q.y * 92 + q.x * 22 + field(warpX, q) * 0.9), 3) * 0.55
    let toCb = smooth(-0.015, 0.015, a.cerebrum - a.cerebellum)
    let toStem = smooth(-0.02, 0.03, min(a.cerebrum, a.cerebellum) - a.stem)
    return (g * (1 - toCb) + folia * toCb) * (1 - toStem)
}
func fullSDF(_ p: V3) -> Float {
    let b = baseSDF(p)
    if abs(b) > 0.12 { return b }
    return b + 0.058 * groove(p)
}

// MARK: - Сетка (surface nets)

let lo = V3(-1.12, -1.12, -0.72), hi = V3(1.14, 0.84, 0.72)
let cell: Float = 0.0105
let nx = Int((hi.x - lo.x) / cell), ny = Int((hi.y - lo.y) / cell), nz = Int((hi.z - lo.z) / cell)
func at(_ i: Int, _ j: Int, _ k: Int) -> Int { i + nx * (j + ny * k) }
func pos(_ i: Int, _ j: Int, _ k: Int) -> V3 { lo + V3(Float(i), Float(j), Float(k)) * cell }

var grid = [Float](repeating: 0, count: nx * ny * nz)
grid.withUnsafeMutableBufferPointer { buf in
    nonisolated(unsafe) let b = buf
    DispatchQueue.concurrentPerform(iterations: nz) { k in
        for j in 0..<ny { for i in 0..<nx { b[at(i, j, k)] = fullSDF(pos(i, j, k)) } }
    }
}

var verts: [V3] = [], vid = [Int32](repeating: -1, count: nx * ny * nz), tris: [UInt32] = []
let corners = (0..<8).map { ($0 & 1, ($0 >> 1) & 1, ($0 >> 2) & 1) }
for k in 0..<nz - 1 { for j in 0..<ny - 1 { for i in 0..<nx - 1 {
    var v = [Float](repeating: 0, count: 8), mask = 0
    for c in 0..<8 {
        v[c] = grid[at(i + corners[c].0, j + corners[c].1, k + corners[c].2)]
        if v[c] < 0 { mask |= 1 << c }
    }
    if mask == 0 || mask == 255 { continue }
    var sum = V3.zero, n: Float = 0
    for a in 0..<8 { for bit in [1, 2, 4] where a & bit == 0 {
        let b = a | bit
        if (v[a] < 0) != (v[b] < 0) {
            let t = v[a] / (v[a] - v[b])
            let pa = V3(Float(corners[a].0), Float(corners[a].1), Float(corners[a].2))
            let pb = V3(Float(corners[b].0), Float(corners[b].1), Float(corners[b].2))
            sum += pa + (pb - pa) * t; n += 1
        }
    } }
    vid[at(i, j, k)] = Int32(verts.count)
    verts.append(pos(i, j, k) + sum / n * cell)
} } }
func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ flip: Bool) {
    let q = [vid[a], vid[b], vid[c], vid[d]]
    if q.contains(-1) { return }
    let u = q.map { UInt32($0) }
    tris += flip ? [u[0], u[2], u[1], u[0], u[3], u[2]] : [u[0], u[1], u[2], u[0], u[2], u[3]]
}
for k in 1..<nz - 1 { for j in 1..<ny - 1 { for i in 1..<nx - 1 {
    let s = grid[at(i, j, k)] < 0
    if s != (grid[at(i + 1, j, k)] < 0) { quad(at(i, j - 1, k - 1), at(i, j, k - 1), at(i, j, k), at(i, j - 1, k), !s) }
    if s != (grid[at(i, j + 1, k)] < 0) { quad(at(i - 1, j, k - 1), at(i - 1, j, k), at(i, j, k), at(i, j, k - 1), !s) }
    if s != (grid[at(i, j, k + 1)] < 0) { quad(at(i - 1, j - 1, k), at(i, j - 1, k), at(i, j, k), at(i - 1, j, k), !s) }
} } }

func gradient(_ p: V3) -> V3 {
    let e: Float = 0.007
    return normalize(V3(fullSDF(p + V3(e, 0, 0)) - fullSDF(p - V3(e, 0, 0)),
                        fullSDF(p + V3(0, e, 0)) - fullSDF(p - V3(0, e, 0)),
                        fullSDF(p + V3(0, 0, e)) - fullSDF(p - V3(0, 0, e))))
}

// MARK: - Дорожки

// Разводка как на плате: сетка в плоскости экрана, повороты по 45°, проекция на поверхность.
let h: Float = 0.030
let gw = Int((hi.x - lo.x) / h), gh = Int((hi.y - lo.y) / h)
struct C: Hashable { var x: Int; var y: Int }
func surfaceZ(_ x: Float, _ y: Float) -> Float? {
    var z: Float = 0.9
    for _ in 0..<160 {
        let d = baseSDF(V3(x, y, z))
        if d < 0.0008 { return z }
        z -= max(d * 0.7, 0.0008)
        if z < 0 { return nil }
    }
    return nil
}
func wx(_ c: C) -> Float { lo.x + (Float(c.x) + 0.5) * h }
func wy(_ c: C) -> Float { lo.y + (Float(c.y) + 0.5) * h }
var zmap: [C: Float] = [:]
for y in 0..<gh { for x in 0..<gw {
    let c = C(x: x, y: y)
    guard let z = surfaceZ(wx(c), wy(c)) else { continue }
    let p = V3(wx(c), wy(c), z), e: Float = 0.01
    let g = normalize(V3(baseSDF(p + V3(e, 0, 0)) - baseSDF(p - V3(e, 0, 0)),
                         baseSDF(p + V3(0, e, 0)) - baseSDF(p - V3(0, e, 0)),
                         baseSDF(p + V3(0, 0, e)) - baseSDF(p - V3(0, 0, e))))
    if g.z > 0.34 { zmap[c] = z }
} }

let chipC = C(x: Int((-0.02 - lo.x) / h), y: Int((0.14 - lo.y) / h))
let chipR = 5
let dirs = [C(x: 1, y: 0), C(x: 1, y: 1), C(x: 0, y: 1), C(x: -1, y: 1), C(x: -1, y: 0), C(x: -1, y: -1), C(x: 0, y: -1), C(x: 1, y: -1)]
var used = Set<C>()
var diag = Set<[Int]>()
for y in -chipR...chipR { for x in -chipR...chipR { used.insert(C(x: chipC.x + x, y: chipC.y + y)) } }

func step(_ c: C, _ d: Int) -> C? {
    let n = C(x: c.x + dirs[d & 7].x, y: c.y + dirs[d & 7].y)
    guard let z = zmap[n], !used.contains(n) else { return nil }
    if let z0 = zmap[c], abs(z - z0) > 0.10 { return nil }
    if d & 1 == 1 {
        // запрет на пересечение двух диагоналей в одной клетке
        if diag.contains([min(c.x, n.x), min(c.y, n.y)]) { return nil }
    }
    return n
}
struct Trace { var cells: [C]; var dir: Int; var home: Int; var left: Int; var main: Bool; var alive = true }
var traces: [Trace] = []
func advance(_ t: inout Trace) {
    guard t.alive, t.left > 0 else { t.alive = false; return }
    var order = [0, 1, -1, 2, -2]
    if rng.f() < 0.5 { order = [0, -1, 1, -2, 2] }
    if t.cells.count > 3, rng.f() < 0.13 { order.swapAt(0, 1) }
    for o in order {
        let d = (t.dir + o + 16) & 7
        let dev = min((d - t.home + 16) & 7, (t.home - d + 16) & 7)
        if dev > 2 { continue }
        if let n = step(t.cells.last!, d) {
            if d & 1 == 1 { let c = t.cells.last!; diag.insert([min(c.x, n.x), min(c.y, n.y)]) }
            t.cells.append(n); used.insert(n); t.dir = d; t.left -= 1
            return
        }
    }
    t.alive = false
}
// Главные дорожки от чипа растут одновременно, поэтому идут параллельными шинами.
for side in 0..<4 { for i in -(chipR - 1)...(chipR - 1) {
    let d = side * 2, o = dirs[d]
    let c = C(x: chipC.x + o.x * chipR + (o.x == 0 ? i : 0), y: chipC.y + o.y * chipR + (o.y == 0 ? i : 0))
    traces.append(Trace(cells: [c], dir: d, home: d, left: Int(rng.f(9, 46)), main: true))
} }
while traces.contains(where: { $0.alive }) { for i in traces.indices { advance(&traces[i]) } }
// Ответвления.
for _ in 0..<260 {
    let t = traces[Int.random(in: 0..<traces.count, using: &rng)]
    guard t.cells.count > 4 else { continue }
    let c = t.cells[Int.random(in: 2..<t.cells.count, using: &rng)]
    let d = (t.dir + (rng.f() < 0.5 ? 1 : -1) * Int(rng.f(1, 3)) + 16) & 7
    var b = Trace(cells: [c], dir: d, home: d, left: Int(rng.f(4, 22)), main: false)
    while b.alive { advance(&b) }
    if b.cells.count >= 4 { traces.append(b) }
}
// Заполнение пустых мест.
let free = zmap.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.shuffled(using: &rng)
for c in free where !used.contains(c) {
    let d = Int(rng.f(0, 8))
    var b = Trace(cells: [c], dir: d, home: d, left: Int(rng.f(4, 20)), main: false)
    used.insert(c)
    while b.alive { advance(&b) }
    if b.cells.count >= 4 { traces.append(b) } else { b.cells.dropFirst().forEach { used.remove($0) } }
}

// MARK: - Запись

var out = Data()
func put(_ v: [Float]) { v.withUnsafeBytes { out.append(contentsOf: $0) } }
func put(_ v: [UInt32]) { v.withUnsafeBytes { out.append(contentsOf: $0) } }
func p3(_ c: C) -> V3 { V3(wx(c), wy(c), (zmap[c] ?? 0) + 0.009) }

var chipZ: Float = 0
for y in -chipR...chipR { for x in -chipR...chipR { chipZ = max(chipZ, zmap[C(x: chipC.x + x, y: chipC.y + y)] ?? 0) } }
let chipPos = V3(wx(chipC), wy(chipC), chipZ + 0.035)

var segs: [Float] = [], nodes: [Float] = []
for t in traces {
    let seed = rng.f(), width: Float = t.main ? 0.0052 : 0.0038, bright: Float = t.main ? 1 : rng.f(0.45, 0.8)
    var d: Float = 0
    let pts = t.cells.map(p3)
    let total = zip(pts, pts.dropFirst()).reduce(Float(0)) { $0 + distance($1.0, $1.1) }
    for (a, b) in zip(pts, pts.dropFirst()) {
        let l = distance(a, b)
        segs += [a.x, a.y, a.z, d, b.x, b.y, b.z, d + l, width, seed, bright, total]
        d += l
    }
    func node(_ p: V3, _ r: Float, _ dist: Float, _ kind: Float) { nodes += [p.x, p.y, p.z, r, dist, seed, kind, total] }
    node(pts.last!, t.main ? 0.0098 : rng.f(0.0062, 0.0085), total, rng.f() < 0.45 ? 1 : 0)
    if !t.main, rng.f() < 0.6 { node(pts[0], 0.0058, 0, 0) }
}
var vdata: [Float] = []
vdata.reserveCapacity(verts.count * 8)
for v in verts { let n = gradient(v); vdata += [v.x, v.y, v.z, groove(v), n.x, n.y, n.z, 0] }

put([0x314E5242, UInt32(verts.count), UInt32(tris.count), UInt32(segs.count / 12), UInt32(nodes.count / 8)] as [UInt32])
put([chipPos.x, chipPos.y, chipPos.z, (Float(chipR) - 0.35) * h])
put(vdata); put(tris); put(segs); put(nodes)
try! out.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("вершин \(verts.count), треугольников \(tris.count / 3), дорожек \(traces.count), отрезков \(segs.count / 12), узлов \(nodes.count / 8), \(out.count / 1024) КБ, чип \(chipPos)")
