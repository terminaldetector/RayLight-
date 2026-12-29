package geomodbsp

import (
	"path/filepath"
	"regexp"
	"strings"
)

const prefix = "d6_geo_bsp_"

var unsafeName = regexp.MustCompile(`[^a-z0-9_]`)

func Name(source string) string {
	base := filepath.Base(source)
	stem := unsafeName.ReplaceAllString(strings.ToLower(strings.TrimSuffix(base, filepath.Ext(base))), "_")
	stem = strings.TrimPrefix(stem, "d6_")
	if len(stem) > 42 {
		stem = stem[:42]
	}
	if stem == "" {
		return ""
	}
	return prefix + stem
}
func IsMap(name string) bool {
	return strings.HasPrefix(name, prefix) && len(name) > len(prefix) && len(name) <= len(prefix)+42 && !unsafeName.MatchString(name)
}
