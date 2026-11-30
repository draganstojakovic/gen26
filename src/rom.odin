package main

import "core:bytes"
import "core:compress/deflate"
import "core:encoding/endian"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strings"

MAX_ROM_SIZE :: 16 * 1024 * 1024

Rom_Kind :: enum {
	Unknown,
	Plain, // "SEGA" at 0x100
	SMD,   // Super Magic Drive interleaved (the core de-interleaves it itself)
}

// Rom_Image is a ROM ready to hand to the core. `name` is the real ROM file name (the inner
// name for a zip), which the core uses to pick the system by extension.
Rom_Image :: struct {
	name: string,
	data: []byte,
	crc:  u32,
	kind: Rom_Kind,
}

rom_image_destroy :: proc(r: ^Rom_Image) {
	delete(r.name)
	delete(r.data)
	r^ = {}
}

ROM_EXTS := [?]string{".md", ".bin", ".gen", ".smd"}

has_rom_ext :: proc(name: string) -> bool {
	e := filepath.ext(name)
	for x in ROM_EXTS {
		if strings.equal_fold(e, x) {return true}
	}
	return false
}

is_zip_name :: proc(name: string) -> bool {
	return strings.equal_fold(filepath.ext(name), ".zip")
}

// rom_kind inspects a ROM header. Plain carts carry "SEGA" at 0x100; SMD dumps have a 512 byte
// header with 0xAA 0xBB at offsets 8 and 9 and a size of 512 + n*16 KiB.
rom_kind :: proc(d: []byte) -> Rom_Kind {
	if len(d) >= 0x104 && string(d[0x100:0x104]) == "SEGA" {return .Plain}
	if len(d) >= 512 + 0x4000 && d[8] == 0xAA && d[9] == 0xBB && (len(d) - 512) % 0x4000 == 0 {return .SMD}
	// Headerless-with-copier-header plain ROM: "SEGA" at 0x300.
	if len(d) >= 0x304 && string(d[0x300:0x304]) == "SEGA" {return .Plain}
	return .Unknown
}

// ---- ZIP ---------------------------------------------------------------------------

Zip_Entry :: struct {
	name:    string, // slice into the archive buffer
	method:  u16,
	crc:     u32,
	csize:   int,
	usize:   int,
	lh_off:  int,
}

Zip_Error :: enum {
	None,
	Not_A_Zip,
	Unsupported, // encrypted / zip64 / unknown method
	Corrupt,
	No_ROM,
	Too_Large,
	Bad_CRC,
}

@(private = "file")
u16_at :: proc(d: []byte, o: int) -> (v: u16, ok: bool) {
	if o < 0 || o + 2 > len(d) {return}
	return endian.get_u16(d[o:], .Little)
}

@(private = "file")
u32_at :: proc(d: []byte, o: int) -> (v: u32, ok: bool) {
	if o < 0 || o + 4 > len(d) {return}
	return endian.get_u32(d[o:], .Little)
}

// zip_entries lists the central directory. Returned entry names point into `d`.
zip_entries :: proc(d: []byte, allocator := context.allocator) -> (list: [dynamic]Zip_Entry, err: Zip_Error) {
	list.allocator = allocator
	// End of central directory: scan back (max comment 64 KiB).
	eocd := -1
	for i := len(d) - 22; i >= max(0, len(d) - 22 - 65535); i -= 1 {
		if sig, ok := u32_at(d, i); ok && sig == 0x06054b50 {
			eocd = i
			break
		}
	}
	if eocd < 0 {return list, .Not_A_Zip}
	count, _ := u16_at(d, eocd + 10)
	cd_off, _ := u32_at(d, eocd + 16)
	if count == 0xFFFF || cd_off == 0xFFFFFFFF {return list, .Unsupported} // zip64
	p := int(cd_off)
	for _ in 0 ..< int(count) {
		sig, ok := u32_at(d, p)
		if !ok || sig != 0x02014b50 {return list, .Corrupt}
		flags, _ := u16_at(d, p + 8)
		method, _ := u16_at(d, p + 10)
		crc, _ := u32_at(d, p + 16)
		csize, _ := u32_at(d, p + 20)
		usize, _ := u32_at(d, p + 24)
		nlen, _ := u16_at(d, p + 28)
		xlen, _ := u16_at(d, p + 30)
		clen, _ := u16_at(d, p + 32)
		off, _ := u32_at(d, p + 42)
		if p + 46 + int(nlen) > len(d) {return list, .Corrupt}
		name := string(d[p + 46:][:nlen])
		e := Zip_Entry{name, method, crc, int(csize), int(usize), int(off)}
		if flags & 1 != 0 {e.method = 0xFFFF} // encrypted -> unsupported
		append(&list, e)
		p += 46 + int(nlen) + int(xlen) + int(clen)
	}
	return list, .None
}

// zip_extract returns the decompressed bytes of one entry. verify checks the stored CRC32.
zip_extract :: proc(d: []byte, e: Zip_Entry, verify: bool) -> (out: []byte, err: Zip_Error) {
	if e.usize > MAX_ROM_SIZE {return nil, .Too_Large}
	sig, ok := u32_at(d, e.lh_off)
	if !ok || sig != 0x04034b50 {return nil, .Corrupt}
	nlen, _ := u16_at(d, e.lh_off + 26)
	xlen, _ := u16_at(d, e.lh_off + 28)
	start := e.lh_off + 30 + int(nlen) + int(xlen)
	if start < 0 || start + e.csize > len(d) {return nil, .Corrupt}
	src := d[start:][:e.csize]
	switch e.method {
	case 0:
		out = make([]byte, len(src))
		copy(out, src)
	case 8:
		buf: [dynamic]byte
		if derr := deflate.inflate_raw(&buf, src, e.usize, MAX_ROM_SIZE); derr != nil {
			delete(buf)
			return nil, .Corrupt
		}
		out = buf[:]
	case:
		return nil, .Unsupported
	}
	if verify && hash.crc32(out) != e.crc {
		delete(out)
		return nil, .Bad_CRC
	}
	return out, .None
}

// zip_pick_rom chooses the first entry that looks like a Genesis ROM: a ROM extension,
// preferring one whose extracted header is valid.
zip_pick_rom :: proc(d: []byte, verify: bool) -> (img: Rom_Image, err: Zip_Error) {
	list, lerr := zip_entries(d, context.temp_allocator)
	if lerr != .None {return {}, lerr}
	fallback: Maybe(Zip_Entry)
	for e in list {
		if strings.has_suffix(e.name, "/") || !has_rom_ext(e.name) {continue}
		if e.method == 0xFFFF {return {}, .Unsupported}
		data, xerr := zip_extract(d, e, verify)
		if xerr != .None {return {}, xerr}
		kind := rom_kind(data)
		if kind != .Unknown {
			return Rom_Image{strings.clone(filepath.base(e.name)), data, hash.crc32(data), kind}, .None
		}
		if fallback == nil {fallback = e}
		delete(data)
	}
	if e, ok := fallback.?; ok {
		data, xerr := zip_extract(d, e, verify)
		if xerr != .None {return {}, xerr}
		return Rom_Image{strings.clone(filepath.base(e.name)), data, hash.crc32(data), .Unknown}, .None
	}
	return {}, .No_ROM
}

// rom_load reads a ROM from a raw file or from the first Genesis ROM inside a zip.
rom_load :: proc(path: string, verify: bool) -> (img: Rom_Image, msg: string) {
	if !is_zip_name(path) && !has_rom_ext(path) {
		return {}, "unsupported file type"
	}
	file, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {return {}, fmt.tprintf("cannot read file: %v", rerr)}
	if is_zip_name(path) {
		defer delete(file)
		i, zerr := zip_pick_rom(file, verify)
		if zerr != .None {return {}, fmt.tprintf("zip: %v", zerr)}
		return i, ""
	}
	if len(file) > MAX_ROM_SIZE {
		delete(file)
		return {}, "file too large"
	}
	return Rom_Image{strings.clone(filepath.base(path)), file, hash.crc32(file), rom_kind(file)}, ""
}

// keep bytes import used by tests/tools building archives
_ :: bytes
