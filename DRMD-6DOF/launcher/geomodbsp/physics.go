package geomodbsp

import (
	"encoding/hex"
	"math"
	"regexp"
	"strconv"
)

// Edge adjacency of one 8-vertex box from our Relay Vault floor. Coordinates,
// bounds, tree, surface indices and lengths are rebuilt for each destination.
// A Source world must have a valid static solid at index zero, even when all
// its playable geometry has moved to entities.
const boxTopology = "d000000000000000041500000c0000000080000104000d0003002d0002000200018000010400fe7f0200140001000f000260000105001d0000001f0003000200036000010500fe7f0300f37f0400030004a00001060016000500fd7f0400020005a000010600fe7f0400f17f01000200062000010600fe7f0100ec7f02000200072000010600fe7f0200100007000200080000010600fe7f0700080000000200090000010600fe7f0000e37f0500ea7f0a4000010300e17f0000f87f070002000b4000010300fe7f0700f07f0200d37f"

func physicsBounds(b box) (vec, vec) {
	const metre = .0254
	return vec{b.lo[0] * metre, -b.hi[2] * metre, b.lo[1] * metre}, vec{b.hi[0] * metre, -b.lo[2] * metre, b.hi[1] * metre}
}

func collisionShell(walls []box) []byte {
	const root = 48 + 336*6
	const size = root + 28*11
	data := make([]byte, 32+size)
	put(data, 0, size+28)
	copy(data[4:], "VPHY")
	put(data, 8, 256)
	put(data, 12, size)
	for i := 16; i < 28; i += 4 {
		putf(data, i, 1)
	}
	body := data[32:]
	put(body, 28, size<<8|250)
	put(body, 32, root)
	copy(body[44:], "IVPS")
	table, err := hex.DecodeString(boxTopology)
	check(err == nil && len(table) == 208, "invalid collision topology")
	for j, q := range walls {
		lo, hi := physicsBounds(q)
		hull := body[48+j*336:]
		copy(hull, table)
		put(hull, 4, j)
		for k, bits := range []int{3, 4, 6, 7, 5, 1, 0, 2} {
			v := lo
			for a := range v {
				if bits&(1<<a) != 0 {
					v[a] = hi[a]
				}
			}
			putv(hull, 208+16*k, v)
		}
	}
	cursor := root
	var emit func(int, int)
	emit = func(a, b int) {
		pos := cursor
		cursor += 28
		n := body[pos:]
		lo, hi := physicsBounds(walls[a])
		for _, w := range walls[a+1 : b] {
			l, h := physicsBounds(w)
			for j := range lo {
				lo[j] = math.Min(lo[j], l[j])
				hi[j] = math.Max(hi[j], h[j])
			}
		}
		var radius2 float64
		for j := range lo {
			putf(n, 8+j*4, (lo[j]+hi[j])*.5)
			radius2 += math.Pow((hi[j]-lo[j])*.5, 2)
		}
		radius := math.Sqrt(radius2) + .001
		putf(n, 20, radius)
		for j := range lo {
			n[24+j] = byte(min(255, 1+int(math.Ceil(127*(hi[j]-lo[j])/radius))))
		}
		if b-a == 1 {
			put(n, 4, 48+336*a-pos)
			return
		}
		mid := (a + b) / 2
		emit(a, mid)
		put(n, 0, cursor-pos)
		emit(mid, b)
	}
	emit(0, 6)
	copy(body[:12], body[root+8:root+20])
	// Unit-mass box inertia in IVP coordinates.
	lo, hi := physicsBounds(walls[0])
	for _, w := range walls[1:] {
		l, h := physicsBounds(w)
		for j := range lo {
			lo[j] = math.Min(lo[j], l[j])
			hi[j] = math.Max(hi[j], h[j])
		}
	}
	for j := range lo {
		u, v := (j+1)%3, (j+2)%3
		putf(body, 12+4*j, (math.Pow(hi[u]-lo[u], 2)+math.Pow(hi[v]-lo[v], 2))/12)
	}
	putf(body, 24, real(body, root+20))
	return data
}

var physBlock = regexp.MustCompile(`(?is)\b(fluid|materialtable)\s*\{[^{}]*\}`)
var physIndex = regexp.MustCompile(`(?i)"index"\s*"([0-9]+)"`)

func (m *level) physics(walls []box) {
	lump := m.lumps[29]
	check(len(lump) >= 32 && field(lump, 0) == 0, "missing world VPhysics model")
	n, keys, count := field(lump, 4), field(lump, 8), field(lump, 12)
	check(n > 0 && count > 0 && count < 4096 && keys >= 0, "invalid physics lengths")
	blobs := get(lump, 16, n)
	text := get(lump, 16+n, keys)
	extra := lump[16+n+keys:]
	var solids [][]byte
	for i := 0; i < count; i++ {
		size := field(blobs, 0) + 4
		check(size >= 4, "invalid VPhysics solid")
		solids = append(solids, get(blobs, 0, size))
		blobs = blobs[size:]
	}
	check(len(blobs) == 0, "unknown VPhysics encoding")
	out := collisionShell(walls)
	blocks := "staticsolid {\n\"index\" \"0\"\n\"contents\" \"33570827\"\n}\n"
	kept := 1
	for _, item := range physBlock.FindAllString(string(text), -1) {
		if ix := physIndex.FindStringSubmatchIndex(item); ix != nil {
			index, e := strconv.Atoi(item[ix[2]:ix[3]])
			check(e == nil && index > 0 && index < len(solids), "invalid fluid solid")
			out = append(out, solids[index]...)
			item = item[:ix[2]] + strconv.Itoa(kept) + item[ix[3]:]
			kept++
		}
		blocks += item + "\n"
	}
	blocks += "\x00"
	head := make([]byte, 16)
	put(head, 4, len(out))
	put(head, 8, len(blocks))
	put(head, 12, kept)
	out = append(append(head, out...), blocks...)
	m.lumps[29] = append(out, extra...)
	m.modified[29] = true
}
