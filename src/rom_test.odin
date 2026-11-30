package main

import "core:encoding/endian"
import "core:hash"
import "core:testing"

// build_zip makes a one-entry zip in memory (method 0 = stored, 8 = raw deflate bytes given).
@(private = "file")
build_zip :: proc(name: string, method: u16, stored: []byte, usize: int, crc: u32) -> []byte {
	b: [dynamic]byte
	put16 :: proc(b: ^[dynamic]byte, v: u16) {
		t: [2]byte
		endian.put_u16(t[:], .Little, v)
		append(b, ..t[:])
	}
	put32 :: proc(b: ^[dynamic]byte, v: u32) {
		t: [4]byte
		endian.put_u32(t[:], .Little, v)
		append(b, ..t[:])
	}
	// local header
	put32(&b, 0x04034b50); put16(&b, 20); put16(&b, 0); put16(&b, method); put16(&b, 0); put16(&b, 0)
	put32(&b, crc); put32(&b, u32(len(stored))); put32(&b, u32(usize)); put16(&b, u16(len(name))); put16(&b, 0)
	append(&b, ..transmute([]byte)name)
	append(&b, ..stored)
	cd := len(b)
	put32(&b, 0x02014b50); put16(&b, 20); put16(&b, 20); put16(&b, 0); put16(&b, method); put16(&b, 0); put16(&b, 0)
	put32(&b, crc); put32(&b, u32(len(stored))); put32(&b, u32(usize)); put16(&b, u16(len(name)))
	put16(&b, 0); put16(&b, 0); put16(&b, 0); put16(&b, 0); put32(&b, 0); put32(&b, 0)
	append(&b, ..transmute([]byte)name)
	cdsize := len(b) - cd
	put32(&b, 0x06054b50); put16(&b, 0); put16(&b, 0); put16(&b, 1); put16(&b, 1)
	put32(&b, u32(cdsize)); put32(&b, u32(cd)); put16(&b, 0)
	return b[:]
}

@(private = "file")
fake_rom :: proc(n: int) -> []byte {
	d := make([]byte, n)
	copy(d[0x100:], "SEGA MEGA DRIVE ")
	return d
}

@(test)
test_rom_kind :: proc(t: ^testing.T) {
	plain := fake_rom(0x4000)
	defer delete(plain)
	testing.expect_value(t, rom_kind(plain), Rom_Kind.Plain)

	smd := make([]byte, 512 + 0x4000)
	defer delete(smd)
	smd[8], smd[9] = 0xAA, 0xBB
	testing.expect_value(t, rom_kind(smd), Rom_Kind.SMD)
	smd[9] = 0
	testing.expect_value(t, rom_kind(smd), Rom_Kind.Unknown)
	testing.expect_value(t, rom_kind(nil), Rom_Kind.Unknown)
}

@(test)
test_rom_ext :: proc(t: ^testing.T) {
	testing.expect(t, has_rom_ext("SONIC.BIN"))
	testing.expect(t, has_rom_ext("a/b/game.smd"))
	testing.expect(t, has_rom_ext("x.Gen"))
	testing.expect(t, has_rom_ext("x.md"))
	testing.expect(t, !has_rom_ext("readme.txt"))
	testing.expect(t, !has_rom_ext("x.zip"))
	testing.expect(t, is_zip_name("A.ZIP"))
}

@(test)
test_zip_stored_and_deflated :: proc(t: ^testing.T) {
	rom := fake_rom(1024)
	defer delete(rom)
	crc := hash.crc32(rom)
	z := build_zip("dir/Sonic.md", 0, rom, len(rom), crc)
	defer delete(z)

	img, err := zip_pick_rom(z, true)
	testing.expect_value(t, err, Zip_Error.None)
	testing.expect_value(t, img.name, "Sonic.md")
	testing.expect_value(t, len(img.data), 1024)
	testing.expect_value(t, img.kind, Rom_Kind.Plain)
	testing.expect_value(t, img.crc, crc)
	rom_image_destroy(&img)

	// Corrupt CRC is rejected when verifying, accepted when not.
	bad := build_zip("Sonic.md", 0, rom, len(rom), crc ~ 1)
	defer delete(bad)
	_, err = zip_pick_rom(bad, true)
	testing.expect_value(t, err, Zip_Error.Bad_CRC)
	img2, err2 := zip_pick_rom(bad, false)
	testing.expect_value(t, err2, Zip_Error.None)
	rom_image_destroy(&img2)

	// Raw deflate of "KGEN26-TEST-ROM!" x 8 (128 bytes).
	deflated := [?]byte{0xf3,0x76,0x77,0xf5,0x33,0x32,0xd3,0x0d,0x71,0x0d,0x0e,0xd1,0x0d,0xf2,0xf7,0x55,0xf4,0xa6,0x33,0x1f,0x00}
	zd := build_zip("test.bin", 8, deflated[:], 128, 1447450008)
	defer delete(zd)
	img3, err3 := zip_pick_rom(zd, true)
	testing.expect_value(t, err3, Zip_Error.None)
	testing.expect_value(t, len(img3.data), 128)
	testing.expect_value(t, string(img3.data[:16]), "KGEN26-TEST-ROM!")
	testing.expect_value(t, img3.kind, Rom_Kind.Unknown) // extension ok, header not recognised
	rom_image_destroy(&img3)
}

@(test)
test_zip_errors :: proc(t: ^testing.T) {
	_, err := zip_pick_rom([]byte{1, 2, 3}, true)
	testing.expect_value(t, err, Zip_Error.Not_A_Zip)

	txt := transmute([]byte)string("hello")
	z := build_zip("readme.txt", 0, txt, 5, hash.crc32(txt))
	defer delete(z)
	_, err = zip_pick_rom(z, true)
	testing.expect_value(t, err, Zip_Error.No_ROM)

	z2 := build_zip("x.md", 99, txt, 5, 0)
	defer delete(z2)
	_, err = zip_pick_rom(z2, false)
	testing.expect_value(t, err, Zip_Error.Unsupported)

	// Truncated central directory.
	rom := fake_rom(300)
	defer delete(rom)
	z3 := build_zip("x.md", 0, rom, len(rom), hash.crc32(rom))
	defer delete(z3)
	for i in 0 ..< 40 {z3[len(z3) - 22 - 1 - i] = 0xFF} // smash central directory
	_, err = zip_pick_rom(z3, false)
	testing.expect(t, err != .None)
}
