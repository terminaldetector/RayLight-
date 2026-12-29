package geomodbsp

import (
	"bytes"
	"io"

	"github.com/ulikunitz/xz/lzma"
)

// Source stores its own 17-byte envelope around a raw LZMA stream. Supply
// the properties and bounded uncompressed length to a standard LZMA reader.
func inflate(data []byte, size int) []byte {
	check(size > 0 && size <= 128<<20 && len(data) >= 17 && string(data[:4]) == "LZMA" &&
		field(data, 4) == size && field(data, 8) == len(data)-17, "invalid compressed lump")
	var header [13]byte
	copy(header[:5], data[12:17])
	little.PutUint64(header[5:], uint64(size))
	cfg := lzma.ReaderConfig{DictCap: 64 << 20}
	stream, err := cfg.NewReader(io.MultiReader(bytes.NewReader(header[:]), bytes.NewReader(data[17:])))
	check(err == nil, "unsupported LZMA stream")
	out := make([]byte, size)
	_, err = io.ReadFull(stream, out)
	check(err == nil, "truncated LZMA stream")
	return out
}
