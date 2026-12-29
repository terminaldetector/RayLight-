//go:build windows

package main

import (
	"abaddon/launcher/geomodbsp"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"
)

// OPENFILENAMEW. OFN_NOCHANGEDIR keeps the launcher and the game independent
// of the directory in which the user found the map.
type geoOpenFile struct {
	Size                               uint32
	Owner, Instance                    uintptr
	Filter, CustomFilter               *uint16
	MaxFilter, FilterIndex             uint32
	File                               *uint16
	MaxFile                            uint32
	FileTitle                          *uint16
	MaxTitle                           uint32
	InitialDir, Title                  *uint16
	Flags                              uint32
	FileOffset, FileExtension          uint16
	DefaultExtension                   *uint16
	CustData, Hook, Template, Reserved uintptr
	ReservedFlags, FlagsEx             uint32
}

func chooseGeoBSP(i Installation) string {
	var file [32768]uint16
	filter := append(syscall.StringToUTF16("Source BSP (*.bsp)"), syscall.StringToUTF16("*.bsp")...)
	filter = append(filter, 0)
	d := geoOpenFile{Owner: mainWindow, Filter: &filter[0], FilterIndex: 1, File: &file[0], MaxFile: uint32(len(file)),
		InitialDir: wide(filepath.Join(i.GameDir, "maps")), Title: wide("Выберите BSP для создания и запуска копии GeoMod"), Flags: 0x1000 | 0x800 | 0x8 | 0x4 | 0x80000}
	d.Size = uint32(unsafe.Sizeof(d))
	ok, _, _ := syscall.NewLazyDLL("comdlg32.dll").NewProc("GetOpenFileNameW").Call(uintptr(unsafe.Pointer(&d)))
	if ok == 0 {
		return ""
	}
	return syscall.UTF16ToString(file[:])
}

func importGeoBSP(i Installation, source string) (string, string, error) {
	dir := installationDestination(i)
	var err error
	switch i.Target {
	case TargetHL2Native:
		dir, err = validateNativeLaunch(i)
	case TargetHL2Campaign:
		dir, err = campaignInstallPath(i)
		if err == nil {
			err = validateCampaignMod(dir)
		}
	case TargetGMod:
		err = regularFile(filepath.Join(dir, "lua", "entities", "d6_geomod", "excavation.lua"))
	default:
		err = errors.New("Для GeoMod выберите кампанию HL2, SDK или Garry’s Mod")
	}
	if err != nil {
		return "", "", err
	}
	maps := filepath.Join(dir, "maps")
	if err = noLinks(maps, false); err != nil {
		return "", "", err
	}
	if regularFile(filepath.Join(dir, "maps", "d6_geo_bsp_relay_vault.bsp")) != nil {
		return "", "", errors.New("Сначала установите эту сборку Abaddon с поддержкой BSP")
	}
	base := filepath.Base(source)
	loaded := strings.TrimSuffix(base, filepath.Ext(base))
	if geomodbsp.IsMap(loaded) && strings.EqualFold(filepath.Clean(source), filepath.Join(maps, loaded+".bsp")) && regularFile(source) == nil {
		return loaded, "Открываю карту GeoMod " + loaded, nil
	}
	name := geomodbsp.Name(source)
	dst := filepath.Join(maps, name+".bsp")
	if name == "" {
		return "", "", errors.New("Имя карты не распознано")
	}
	r, err := geomodbsp.Convert(source, dst)
	if err != nil {
		if os.IsExist(err) && regularFile(dst) == nil {
			return "", "", fmt.Errorf("Копия уже есть. Для запуска введите в консоли игры map %s. Для новой копии переименуйте исходный файл", name)
		}
		return "", "", err
	}
	return name, fmt.Sprintf("GeoMod • %d разрушаемых объёмов\n%s\nmap %s", r.Boxes, dst, name), nil
}
