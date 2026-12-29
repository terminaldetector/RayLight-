// Package geomodbsp exports a destructible copy of a Source map. It does not
// need a VMF, external compilers, or the order of brushes chosen by VBSP.
package geomodbsp

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
)

const headerSize = 1036

var little = binary.LittleEndian

type vec [3]float64
type box struct {
	lo, hi       vec
	finish, skin int
}
type level struct {
	raw                     []byte
	lumps                   [64][]byte
	versions                [64]int
	modified                [64]bool
	leafSize                int
	worldNodes, worldLeaves []int
	min, max                vec
	pieces                  []box
	report                  Report
}

type Report struct {
	Brushes, Sky, Slopes, Terrain, Boxes, Groups int
}

type badMap string

func check(ok bool, msg string) {
	if !ok {
		panic(badMap(msg))
	}
}
func get(b []byte, i, n int) []byte {
	check(i >= 0 && n >= 0 && i <= len(b)-n, "invalid BSP offset or record size")
	return b[i : i+n : i+n]
}
func field(b []byte, i int) int { return int(int32(little.Uint32(get(b, i, 4)))) }
func short(b []byte, i int) int { return int(little.Uint16(get(b, i, 2))) }
func put(b []byte, i, n int)    { little.PutUint32(get(b, i, 4), uint32(n)) }
func small(b []byte, i, n int)  { little.PutUint16(get(b, i, 2), uint16(n)) }
func real(b []byte, i int) float64 {
	v := float64(math.Float32frombits(little.Uint32(get(b, i, 4))))
	check(!math.IsNaN(v) && math.Abs(v) < 1e8, "invalid floating point coordinate")
	return v
}
func putf(b []byte, i int, x float64) { little.PutUint32(get(b, i, 4), math.Float32bits(float32(x))) }
func vector(b []byte, i int) vec      { return vec{real(b, i), real(b, i+4), real(b, i+8)} }
func putv(b []byte, i int, v vec) {
	for j, x := range v {
		putf(b, i+4*j, x)
	}
}
func (m *level) record(id, index, size int) []byte { return get(m.lumps[id], index*size, size) }
func (m *level) edit(id int) []byte                { m.modified[id] = true; return m.lumps[id] }
func (m *level) add(id, n int) []byte {
	pos := len(m.lumps[id])
	m.lumps[id] = append(m.edit(id), make([]byte, n)...)
	return m.lumps[id][pos:]
}

func (m *level) read() {
	check(len(m.raw) >= headerSize && string(m.raw[:4]) == "VBSP", "not a Source VBSP file")
	v := field(m.raw, 4)
	check(v == 19 || v == 20 || v == 21, "supported desktop BSP versions are 19, 20 and 21")
	budget := 512 << 20
	for i := range m.lumps {
		p := 8 + 16*i
		off, n := field(m.raw, p), field(m.raw, p+4)
		m.versions[i] = field(m.raw, p+8)
		if n == 0 {
			continue
		}
		check(off >= headerSize, "unexpected lump directory")
		m.lumps[i] = get(m.raw, off, n)
		if size := field(m.raw, p+12); size != 0 && i != 35 && i != 40 {
			budget -= size
			check(budget >= 0, "compressed map exceeds 512 MiB unpacked")
			m.lumps[i] = inflate(m.lumps[i], size)
			m.modified[i] = true
		}
	}
	m.leafSize = 32
	if m.versions[10] == 0 {
		m.leafSize = 56
	}
	check(m.versions[10] <= 1, "unsupported leaf layout")
	for id, size := range map[int]int{1: 20, 2: 32, 5: 32, 6: 72, 7: 56, 10: m.leafSize, 14: 48, 16: 2, 17: 2, 18: 12, 19: 8, 44: 4, 58: 56} {
		check(len(m.lumps[id])%size == 0, "nonstandard BSP structure size")
	}
	check(!bytes.Contains(bytes.ToLower(m.lumps[0]), []byte(`"d6_geomod"`)), "already a GeoMod map")
	check(len(m.lumps[0]) > 0 && len(m.lumps[14]) > 0, "missing world model")
}

// Walk only model zero. A door, ladder, trigger or other inline model owns
// independent leaves, even if its brush number precedes a world brush.
func (m *level) collect(root int, world bool) map[int]bool {
	ids, seen := map[int]bool{}, map[int]bool{}
	stack := []int{root}
	for len(stack) > 0 {
		i := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		if seen[i] {
			continue
		}
		seen[i] = true
		if i >= 0 {
			n := m.record(5, i, 32)
			if world {
				m.worldNodes = append(m.worldNodes, i)
			}
			stack = append(stack, field(n, 4), field(n, 8))
		} else {
			k := -1 - i
			if world {
				m.worldLeaves = append(m.worldLeaves, k)
			}
			l := m.record(10, k, m.leafSize)
			for j := 0; j < short(l, 26); j++ {
				b := short(m.lumps[17], 2*(short(l, 24)+j))
				check(b < len(m.lumps[18])/12, "invalid leaf brush")
				ids[b] = true
			}
		}
	}
	return ids
}

func (m *level) write() []byte {
	// Leave game-lump subfiles at their absolute offsets. The original ZIP
	// must remain the final lump, including on maps with embedded assets.
	pak := m.lumps[40]
	raw := m.raw
	if len(pak) > 0 {
		end := field(raw, 8+16*40)
		if end+len(pak) == len(raw) {
			raw = raw[:end:end]
		}
		m.modified[40] = true
	}
	for i := 0; i <= 64; i++ {
		id := i
		if i == 40 {
			continue
		}
		if i == 64 {
			id = 40
		}
		if !m.modified[id] {
			continue
		}
		p := 8 + 16*id
		data := m.lumps[id]
		off := field(raw, p)
		if len(data) == 0 {
			off = 0
		} else if len(data) > field(raw, p+4) || id == 40 {
			raw = append(raw, make([]byte, (-len(raw))&3)...)
			off = len(raw)
			raw = append(raw, data...)
		} else {
			copy(get(raw, off, len(data)), data)
		}
		put(raw, p, off)
		put(raw, p+4, len(data))
		put(raw, p+12, 0)
	}
	return raw
}

// Convert always creates a new file. A bad directory, a limit violation or
// an I/O error cannot truncate the installed map or a previous export.
func Convert(source, destination string) (r Report, err error) {
	defer func() {
		if p := recover(); p != nil {
			if msg, ok := p.(badMap); ok {
				err = errors.New(string(msg))
				return
			}
			panic(p)
		}
	}()
	if !strings.EqualFold(filepath.Ext(source), ".bsp") || !strings.EqualFold(filepath.Ext(destination), ".bsp") {
		return r, errors.New("expected .bsp paths")
	}
	info, e := os.Stat(source)
	if e != nil {
		return r, e
	}
	check(info.Mode().IsRegular() && info.Size() <= 1024*1024*1024, "invalid map file size")
	data, e := os.ReadFile(source)
	if e != nil {
		return r, e
	}
	m := level{raw: data}
	m.read()
	m.extract()
	m.export()
	out := m.write()
	f, e := os.OpenFile(destination, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0644)
	if e != nil {
		return r, e
	}
	_, e = f.Write(out)
	if closeErr := f.Close(); e == nil {
		e = closeErr
	}
	if e != nil {
		os.Remove(destination)
		return r, e
	}
	return m.report, nil
}

func (r Report) String() string {
	return fmt.Sprintf("%d world brushes (%d sloped), %d displacement surfaces, %d sky volumes -> %d cuttable boxes in %d entities", r.Brushes, r.Slopes, r.Terrain, r.Sky, r.Boxes, r.Groups)
}
