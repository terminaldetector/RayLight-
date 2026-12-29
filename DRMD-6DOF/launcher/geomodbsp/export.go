package geomodbsp

import (
	"bytes"
	"fmt"
	"math"
	"sort"
)

// Remove world data from all three queries: camera/visibility, CM traces,
// and rigid-body physics. Water faces and entity model ranges survive.
func (m *level) clearWorld() {
	nodes, leaves := m.edit(5), m.edit(10)
	faces := 7
	if len(m.lumps[faces]) == 0 {
		faces = 58
	}
	water := func(i int) bool {
		t := short(m.record(faces, i, 56), 10)
		return t != 65535 && field(m.record(6, t, 72), 64)&8 != 0
	}
	for _, id := range m.worldNodes {
		node := get(nodes, 32*id, 32)
		start, n := short(node, 24), short(node, 26)
		// Preserve runs of coplanar liquid faces on the original node.
		keep, count := 0, 0
		for i := start; i < start+n; i++ {
			if water(i) && (count == 0 || i == keep+count) {
				if count == 0 {
					keep = i
				}
				count++
			}
		}
		small(node, 24, keep)
		small(node, 26, count)
		small(node, 28, -1)
	}
	// Allocate new reference ranges. Some compilers deduplicate slices in
	// these arrays, so never edit inline model references through an alias.
	newBrush, newFace := []byte{}, []byte{}
	world := map[int]bool{}
	for _, idx := range m.worldLeaves {
		world[idx] = true
	}
	for i := 0; i < len(leaves)/m.leafSize; i++ {
		l := get(leaves, i*m.leafSize, m.leafSize)
		if world[i] {
			// A pilot can now enter formerly solid leaves. Force one PVS.
			put(l, 0, field(l, 0)&^(solidMask|clipMask|0x40|0x80))
			small(l, 4, 0)
			small(l, 6, 1)
		}
		for _, offset := range []int{20, 24} {
			dst, id := &newFace, 16
			if offset == 24 {
				dst, id = &newBrush, 17
			}
			start, n := short(l, offset), short(l, offset+2)
			first := len(*dst) / 2
			for j := start; j < start+n; j++ {
				ref := m.record(id, j, 2)
				idx := short(ref, 0)
				if world[i] {
					if id == 17 && field(m.record(18, idx, 12), 8) == 0 {
						continue
					}
					if id == 16 && !water(idx) {
						continue
					}
				}
				*dst = append(*dst, ref...)
			}
			check(len(*dst)/2 < 65536, "too many leaf references")
			small(l, offset, first)
			small(l, offset+2, len(*dst)/2-first)
		}
	}
	m.lumps[16], m.lumps[17] = newFace, newBrush
	m.modified[16], m.modified[17] = true, true
	// A valid PVS/PAS for the new single cluster. Every new breach sees
	// and hears the same set. Drop baked overlays and static occlusion.
	vis := make([]byte, 14)
	put(vis, 0, 1)
	put(vis, 4, 12)
	put(vis, 8, 13)
	vis[12], vis[13] = 1, 1
	m.lumps[4] = vis
	m.modified[4] = true
	// Entity I/O can still toggle func_occluder by numeric index. Preserve
	// the slots while dropping their polygons, so a toggle cannot hide a hole.
	if len(m.lumps[9]) != 0 {
		occ := m.edit(9)
		stride := 40
		if m.versions[9] < 2 {
			stride = 36
		}
		count := field(occ, 0)
		check(count >= 0 && count <= (len(occ)-4)/stride, "unsupported occluder records")
		for j := 0; j < count; j++ {
			put(occ, 4+stride*j, 1)
			put(occ, 12+stride*j, 0)
		}
	}
	for _, id := range []int{45, 50, 60, 61} {
		m.lumps[id] = nil
		m.modified[id] = true
	}
}

func (m *level) addPlane(axis int, coord float64) int {
	idx := len(m.lumps[1]) / 20
	check(idx+2 <= 65536 && idx%2 == 0, "unsupported plane table")
	for _, sign := range []float64{1, -1} {
		p := m.add(1, 20)
		putf(p, 4*axis, sign)
		putf(p, 12, sign*coord)
		put(p, 16, axis)
	}
	return idx
}

func (m *level) shell() []box {
	var outer box
	for j := range m.min {
		outer.lo[j] = math.Max(-16368, math.Floor(m.min[j])-768)
		outer.hi[j] = math.Min(16368, math.Ceil(m.max[j])+768)
		check(outer.lo[j]+32 < m.min[j] && outer.hi[j]-32 > m.max[j], "no room beyond the Source world limits")
	}
	putv(m.edit(14), 0, outer.lo)
	putv(m.edit(14), 12, outer.hi)
	var walls []box
	start := len(m.lumps[5]) / 32
	check(start+6 <= 65536 && len(m.lumps[10])/m.leafSize+6 < 65536, "CM node budget exceeded")
	orig := append([]byte(nil), m.record(5, 0, 32)...)
	copy(m.add(5, 32), orig)
	m.add(5, 32*5)
	for side := 0; side < 6; side++ {
		axis := side / 2
		high := side%2 == 1
		q := outer
		if high {
			q.lo[axis] = outer.hi[axis] - 16
		} else {
			q.hi[axis] = outer.lo[axis] + 16
		}
		walls = append(walls, q)
		// All surfaces lie outside the original level, including the former floor.
		idx := len(m.lumps[18]) / 12
		check(idx < 8192 && len(m.lumps[19])/8+6 <= 65536 && len(m.lumps[17])/2 < 65536, "CM brush budget exceeded")
		brush := m.add(18, 12)
		put(brush, 0, len(m.lumps[19])/8)
		put(brush, 4, 6)
		put(brush, 8, 1)
		planeIndex := 0
		for j := 0; j < 3; j++ {
			for sign, x := range []float64{q.lo[j], q.hi[j]} {
				p := m.addPlane(j, x)
				if j == axis && ((sign == 0) == high) {
					planeIndex = p
				}
				s := m.add(19, 8)
				small(s, 0, p+1-sign)
				small(s, 2, 0)
				small(s, 4, -1)
			}
		}
		leafIndex := len(m.lumps[10]) / m.leafSize
		l := m.add(10, m.leafSize)
		put(l, 0, 1)
		small(l, 4, -1)
		small(l, 24, len(m.lumps[17])/2)
		small(l, 26, 1)
		small(l, 28, -1)
		small(m.add(17, 2), 0, idx)
		for _, k := range []int{51, 52} {
			if len(m.lumps[k]) > 0 {
				m.add(k, 4)
			}
		}
		if len(m.lumps[46]) > 0 {
			small(m.add(46, 2), 0, 65535)
		}
		where := start + side
		if side == 0 {
			where = 0
		}
		node := m.record(5, where, 32)
		put(node, 0, planeIndex)
		next := start + (side+1)%6
		if high {
			put(node, 4, -1-leafIndex)
			put(node, 8, next)
		} else {
			put(node, 4, next)
			put(node, 8, -1-leafIndex)
		}
		for j := 0; j < 3; j++ {
			small(l, 8+2*j, int(q.lo[j]))
			small(l, 14+2*j, int(q.hi[j]))
			small(node, 12+j*2, int(outer.lo[j]))
			small(node, 18+j*2, int(outer.hi[j]))
		}
		small(node, 24, 0)
		small(node, 26, 0)
		small(node, 28, -1)
	}
	return walls
}

func touch(a, b box) bool {
	flat := 0
	for j := 0; j < 3; j++ {
		overlap := math.Min(a.hi[j], b.hi[j]) - math.Max(a.lo[j], b.lo[j])
		if overlap < 0 {
			return false
		}
		if overlap == 0 {
			flat++
		}
	}
	return flat <= 1
}

// Mount a disconnected assembly at its lowest foundation(s). A glass brush
// neither anchors its neighbours nor joins two separate structures.
func supports(boxes []box) []int {
	role := make([]int, len(boxes))
	for i, q := range boxes {
		if role[i] != 0 || q.finish == 8 {
			continue
		}
		members := []int{i}
		role[i] = 1
		lowest := q.lo[2]
		for k := 0; k < len(members); k++ {
			part := boxes[members[k]]
			for j, r := range boxes {
				if role[j] == 0 && r.finish != 8 && touch(part, r) {
					role[j] = 1
					members = append(members, j)
					lowest = math.Min(lowest, r.lo[2])
				}
			}
		}
		for _, j := range members {
			if boxes[j].lo[2] == lowest {
				role[j] = 2
			}
		}
	}
	for i, q := range boxes {
		if q.finish == 8 {
			for _, r := range boxes {
				if r.finish != 8 && touch(q, r) {
					role[i] = 1
					break
				}
			}
		}
	}
	return role
}

func emit(b *bytes.Buffer, q box, role int, group string) {
	fmt.Fprintf(b, "{\n\"classname\" \"d6_geomod\"\n\"origin\" \"%g %g %g\"\n\"dimensions\" \"%g %g %g\"\n",
		(q.lo[0]+q.hi[0])*.5, (q.lo[1]+q.hi[1])*.5, (q.lo[2]+q.hi[2])*.5,
		q.hi[0]-q.lo[0], q.hi[1]-q.lo[1], q.hi[2]-q.lo[2])
	fmt.Fprintf(b, "\"finish\" \"%d\"\n\"support\" \"%d\"\n\"facade\" \"%d\"\n", q.finish, role, q.skin)
	if group != "" {
		fmt.Fprintf(b, "\"compound\" \"%s\"\n", group)
	}
	b.WriteString("}\n")
}

// 16 cells x 30 hex characters, below the 511 byte Source network string
// limit. Cells carry six half-unit bounds, finish, six face bits and tex ID.
func pack(group []box) (box, string) {
	q := group[0]
	var payload bytes.Buffer
	for _, part := range group {
		for _, side := range []vec{part.lo, part.hi} {
			for _, x := range side {
				check(x < 16384, "packed coordinate overflow")
				fmt.Fprintf(&payload, "%04x", int(2*x)+32768)
			}
		}
		fmt.Fprintf(&payload, "%x00%03x", part.finish, part.skin)
		for j := range q.lo {
			q.lo[j] = math.Min(q.lo[j], part.lo[j])
			q.hi[j] = math.Max(q.hi[j], part.hi[j])
		}
	}
	q.finish, q.skin = 0, 0
	return q, payload.String()
}

func (m *level) export() {
	m.clearWorld()
	walls := m.shell()
	m.physics(walls)
	var entities bytes.Buffer
	orig := bytes.TrimRight(m.lumps[0], "\x00 \r\n\t")
	check(len(orig) > 0 && orig[len(orig)-1] == '}', "invalid entity lump")
	entities.Write(orig)
	entities.WriteByte('\n')
	// Keep the void out of view. Only these six distant linings are cosmetic.
	for face, q := range walls {
		q.skin = face + 1
		q.finish = 15
		emit(&entities, q, 3, "")
	}
	boxes := m.pieces
	if len(boxes) <= 480 {
		mounts := supports(boxes)
		for i, q := range boxes {
			emit(&entities, q, mounts[i], "")
		}
		m.report.Groups = len(boxes)
	} else {
		// Median cuts keep each compound local without allocating a whole
		// entity per stair, pipe or displacement tile.
		var split func([]box)
		split = func(a []box) {
			if len(a) == 0 {
				return
			}
			q := a[0]
			for _, r := range a[1:] {
				for j := range q.lo {
					q.lo[j] = math.Min(q.lo[j], r.lo[j])
					q.hi[j] = math.Max(q.hi[j], r.hi[j])
				}
			}
			axis := 0
			for j := 1; j < 3; j++ {
				if q.hi[j]-q.lo[j] > q.hi[axis]-q.lo[axis] {
					axis = j
				}
			}
			if len(a) <= 16 && q.hi[axis]-q.lo[axis] <= 8192 {
				envelope, cells := pack(a)
				emit(&entities, envelope, 0, cells)
				m.report.Groups++
				return
			}
			sort.SliceStable(a, func(i, j int) bool { return a[i].lo[axis]+a[i].hi[axis] < a[j].lo[axis]+a[j].hi[axis] })
			mid := len(a) / 2
			if len(a) > 16 {
				mid = ((len(a) + 15) / 16 / 2) * 16
			}
			split(a[:mid])
			split(a[mid:])
		}
		var dense []box
		for _, q := range boxes {
			if q.finish == 8 {
				emit(&entities, q, 0, "")
				m.report.Groups++
			} else {
				dense = append(dense, q)
			}
		}
		split(dense)
	}
	check(m.report.Groups <= 660 && bytes.Count(orig, []byte(`"classname"`))+m.report.Groups+6 < 8192, "map exceeds entity budget")
	entities.WriteByte(0)
	check(entities.Len() < 2*1024*1024, "entity text exceeds 2 MiB")
	m.lumps[0] = entities.Bytes()
	m.modified[0] = true
}
