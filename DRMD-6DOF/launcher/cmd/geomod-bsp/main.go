// GeoMod-BSP may be used as a command line tool or a Windows drop target.
package main

import (
	"abaddon/launcher/geomodbsp"
	"bufio"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
)

func main() {
	target := flag.String("out", "", "destination maps directory (defaults to the source directory)")
	batch := flag.Bool("batch", false, "do not wait for Enter on Windows")
	flag.Parse()
	failed := false
	if flag.NArg() == 0 {
		fmt.Println("Drop an installed .bsp map onto GeoMod-BSP.exe or run GeoMod-BSP -out <maps> <map.bsp> ...")
		failed = true
	}
	for _, source := range flag.Args() {
		dir := *target
		if dir == "" {
			dir = filepath.Dir(source)
		}
		name := geomodbsp.Name(source)
		if name == "" {
			fmt.Fprintln(os.Stderr, "invalid map name")
			failed = true
			continue
		}
		dst := filepath.Join(dir, name+".bsp")
		report, err := geomodbsp.Convert(source, dst)
		if err != nil {
			fmt.Fprintf(os.Stderr, "%s: %s\n", source, err)
			failed = true
			continue
		}
		fmt.Printf("%s\n%s\nmap %s\n", dst, report, name)
	}
	if runtime.GOOS == "windows" && !*batch {
		fmt.Println("Press Enter to close.")
		bufio.NewReader(os.Stdin).ReadString('\n')
	}
	if failed {
		os.Exit(1)
	}
}
