package geomodbsp

import (
	"bytes"
	"math"
	"strings"
)

const (
	solidMask = 1 | 2 | 8 // SOLID, WINDOW, GRATE
	clipMask  = 0x10000 | 0x20000
	waterMask = 16 | 32
)

type plane struct {
	n vec
	d float64
}

func (m *level) surface(i int) (string, int) {
	if i < 0 || i == 65535 {
		return "", 0
	}
	info := m.record(6, i, 72)
	t := field(info, 68)
	if t < 0 {
		return "", 0
	}
	index := field(m.record(2, t, 32), 12)
	check(index >= 0 && index < 4095, "texture ID exceeds protocol")
	start := field(m.record(44, index, 4), 0)
	n := get(m.lumps[43], start, len(m.lumps[43])-start)
	end := bytes.IndexByte(n, 0)
	check(end >= 0, "unterminated texture name")
	return strings.ToLower(string(n[:end])), index + 1
}
func finish(name string) int {
	switch {
	case strings.Contains(name, "glass"):
		return 8
	case strings.Contains(name, "hazzardred"):
		return 7
	case strings.HasPrefix(name, "lights/"):
		return 3
	case strings.HasPrefix(name, "concrete/"), strings.HasPrefix(name, "brick/"):
		return 4
	case strings.HasPrefix(name, "nature/"):
		return 14
	case strings.HasPrefix(name, "metal/"):
		return 5
	default:
		return 0
	}
}
func (m *level) extract() {
	w := m.record(14, 0, 48)
	m.min, m.max = vector(w, 0), vector(w, 12)
	check(field(w, 36) == 0, "nonstandard world headnode")
	ids := m.collect(0, true)
	for i := 1; i < len(m.lumps[14])/48; i++ {
		for b := range m.collect(field(m.record(14, i, 48), 36), false) {
			check(!ids[b], "shared brush across world and submodel")
		}
	}
	for i := 0; i < len(m.lumps[18])/12; i++ {
		if !ids[i] {
			continue
		}
		brush := m.record(18, i, 12)
		flags := field(brush, 8)
		if flags&solidMask != 0 && flags&waterMask == 0 {
			m.brush(brush)
		}
		if flags&(solidMask|clipMask) != 0 && flags&waterMask == 0 {
			put(brush, 8, 0)
			m.modified[18] = true
		}
	}
	m.terrain()
	check(len(m.pieces) > 0, "map has no supported solid world geometry")
	m.report.Boxes = len(m.pieces)
}

func (m *level) brush(b []byte) {
	q := box{lo: vec{-32768, -32768, -32768}, hi: vec{32768, 32768, 32768}}
	first, n := field(b, 0), field(b, 4)
	check(n >= 4 && n <= 256, "invalid brush side count")
	var slants []plane
	// Choose an exposed material rather than a compile-time bevel or nodraw.
	best := ""
	sky := false
	for j := 0; j < n; j++ {
		s := m.record(19, first+j, 8)
		p := m.record(1, short(s, 0), 20)
		v, d := vector(p, 0), real(p, 12)
		a := field(p, 16)
		if a >= 0 && a < 3 && math.Abs(v[a]) > .9999 {
			if v[a] < 0 {
				q.lo[a] = math.Max(q.lo[a], -d)
			} else {
				q.hi[a] = math.Min(q.hi[a], d)
			}
		} else if s[6] == 0 {
			slants = append(slants, plane{v, d})
		}
		if s[6] != 0 {
			continue
		}
		name, skin := m.surface(short(s, 2))
		if strings.HasPrefix(name, "tools/toolssky") {
			sky = true
		}
		if name != "" && !strings.HasPrefix(name, "tools/") && (best == "" || finish(name) == 8) {
			best, q.skin = name, skin
		}
	}
	if sky && best == "" {
		m.report.Sky++
		return
	}
	q.finish = finish(best)
	if field(b, 8)&2 != 0 {
		q.finish = 8
	}
	for j := 0; j < 3; j++ {
		check(q.lo[j] >= -16384 && q.hi[j] <= 16384 && q.lo[j] < q.hi[j], "invalid brush bounds")
	}
	m.report.Brushes++
	if len(slants) == 0 {
		m.addBox(q)
		return
	}
	m.report.Slopes++
	// Solve the actual half-spaces, sampling only along varying dimensions.
	// The tightest direction is solved analytically so a thin wedge remains
	// a wedge rather than a solid bounding box. Bound the subdivision cost.
	cutAxis, score := 0, -1.
	for j := 0; j < 3; j++ {
		var weight float64
		for _, p := range slants {
			weight += math.Abs(p.n[j])
		}
		if v := weight * (q.hi[j] - q.lo[j]); v > score {
			cutAxis, score = j, v
		}
	}
	a, u, v := cutAxis, (cutAxis+1)%3, (cutAxis+2)%3
	count := func(j int) int {
		for _, p := range slants {
			if math.Abs(p.n[j]) > 1e-5 {
				return min(32, int(math.Ceil((q.hi[j]-q.lo[j])/24)))
			}
		}
		return 1
	}
	nu, nv := count(u), count(v)
	for nu*nv > 128 {
		if nu > nv {
			nu = (nu + 1) / 2
		} else {
			nv = (nv + 1) / 2
		}
	}
	before := len(m.pieces)
	for y := 0; y < nv; y++ {
		for x := 0; x < nu; x++ {
			r := q
			du, dv := (q.hi[u]-q.lo[u])/float64(nu), (q.hi[v]-q.lo[v])/float64(nv)
			r.lo[u], r.hi[u] = q.lo[u]+float64(x)*du, q.lo[u]+float64(x+1)*du
			r.lo[v], r.hi[v] = q.lo[v]+float64(y)*dv, q.lo[v]+float64(y+1)*dv
			for _, p := range slants {
				d := p.d - (r.lo[u]+r.hi[u])*.5*p.n[u] - (r.lo[v]+r.hi[v])*.5*p.n[v]
				if p.n[a] > .00001 {
					r.hi[a] = math.Min(r.hi[a], d/p.n[a])
				} else if p.n[a] < -.00001 {
					r.lo[a] = math.Max(r.lo[a], d/p.n[a])
				} else if d < 0 {
					r.hi[a] = r.lo[a]
					break
				}
			}
			m.addBox(r)
		}
	}
	check(len(m.pieces) > before, "degenerate angled brush")
}

func (m *level) addBox(q box) {
	for j := 0; j < 3; j++ {
		q.lo[j] = math.Round(q.lo[j]*2) * .5
		q.hi[j] = math.Round(q.hi[j]*2) * .5
		if q.hi[j] <= q.lo[j] {
			return
		}
		check(q.lo[j] >= -16384 && q.hi[j] <= 16384, "coordinates outside Source limits")
		if q.hi[j]-q.lo[j] > 4096 {
			left := q
			left.hi[j] = q.lo[j] + 4096
			q.lo[j] = left.hi[j]
			m.addBox(left)
			m.addBox(q)
			return
		}
	}
	check(len(m.pieces) < 12000, "map exceeds 12000 destructible volumes")
	m.pieces = append(m.pieces, q)
	for j := 0; j < 3; j++ {
		m.min[j] = math.Min(m.min[j], q.lo[j])
		m.max[j] = math.Max(m.max[j], q.hi[j])
	}
}

// Reconstruct the displacement grid in the SDK's corner order. Each cell
// becomes a cuttable slab with its top at the sampled surface. Cells extend
// down to meet their lowest corner. Never fill all space to the map floor.
func (m *level) terrain() {
	if len(m.lumps[26]) == 0 {
		return
	}
	check(len(m.lumps[26])%176 == 0, "unsupported displacement layout")
	faces := 7
	if len(m.lumps[faces]) == 0 {
		faces = 58
	}
	for index := 0; index < len(m.lumps[26])/176; index++ {
		info := m.record(26, index, 176)
		f := m.record(faces, short(info, 36), 56)
		check(short(f, 8) == 4 && short(f, 12) == index, "invalid displacement face")
		if field(info, 32)&solidMask == 0 {
			continue
		}
		power := field(info, 20)
		check(power >= 2 && power <= 4, "invalid displacement power")
		name, skin := m.surface(short(f, 10))
		start := vector(info, 0)
		var corner [4]vec
		first, best := 0, math.Inf(1)
		for j := 0; j < 4; j++ {
			edge := field(m.lumps[13], 4*(field(f, 4)+j))
			end := 0
			if edge < 0 {
				edge = -edge
				end = 2
			}
			corner[j] = vector(m.lumps[3], 12*short(m.lumps[12], edge*4+end))
			var dist float64
			for k, x := range corner[j] {
				dist += (x - start[k]) * (x - start[k])
			}
			if dist < best {
				first, best = j, dist
			}
		}
		count := 1 << power
		grid := make([]vec, (count+1)*(count+1))
		for k := range grid {
			u, v := float64(k/(count+1))/float64(count), float64(k%(count+1))/float64(count)
			delta := m.record(33, field(info, 12)+k, 20)
			for axis := 0; axis < 3; axis++ {
				l := corner[first][axis]*(1-u) + corner[(first+1)%4][axis]*u
				r := corner[(first+3)%4][axis]*(1-u) + corner[(first+2)%4][axis]*u
				grid[k][axis] = l*(1-v) + r*v + real(delta, axis*4)*real(delta, 12)
			}
		}
		normal := vector(m.lumps[1], 20*short(f, 0))
		axis := 0
		for j := 1; j < 3; j++ {
			if math.Abs(normal[j]) > math.Abs(normal[axis]) {
				axis = j
			}
		}
		positive := (normal[axis] > 0) != (f[2] != 0)
		for y := 0; y < count; y++ {
			for x := 0; x < count; x++ {
				k := y*(count+1) + x
				q := box{lo: grid[k], hi: grid[k], skin: skin, finish: finish(name)}
				avg := 0.
				for _, i := range []int{k, k + 1, k + count + 1, k + count + 2} {
					for j, a := range grid[i] {
						q.lo[j] = math.Min(q.lo[j], a)
						q.hi[j] = math.Max(q.hi[j], a)
					}
					avg += grid[i][axis] * .25
				}
				if positive {
					q.lo[axis] -= 32
					q.hi[axis] = avg
				} else {
					q.hi[axis] += 32
					q.lo[axis] = avg
				}
				m.addBox(q)
			}
		}
		m.report.Terrain++
	}
	for _, id := range []int{26, 28, 32, 33, 34, 48} {
		m.lumps[id] = nil
		m.modified[id] = true
	}
	for _, id := range []int{7, 27, 58} {
		for i := 0; i+56 <= len(m.lumps[id]); i += 56 {
			small(m.edit(id), i+12, 65535)
		}
	}
}
