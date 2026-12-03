package main

import "core:testing"

filter_letters :: proc(text: string, allocator := context.allocator) -> []u8 {
	out := make([]u8, len(text), allocator)
	count := 0
	for ch in text {
		if v := char_value(ch); v != 0 {
			out[count] = u8(value_char(v))
			count += 1
		}
	}
	return out[:count]
}

check_grid :: proc(t: ^testing.T, cipher: Cipher, expected: string) {
	idx := 0
	for grid in cipher.grids {
		for row in 0..<GRID {
			sum := row_sum(grid, row)
			if sum == 0 {
				continue
			}
			testing.expect(t, idx < len(expected), "extra row")
			if idx < len(expected) {
				testing.expect_value(t, sum, char_value(rune(expected[idx])))
			}
			idx += 1

			seen_row: [GRID + 1]bool = {}
			for col in 0..<GRID {
				d := grid[row][col]
				if d == 0 {
					continue
				}
				testing.expect(t, d <= GRID, "digit out of range")
				if d <= GRID {
					testing.expect(t, !seen_row[d], "duplicate in row")
					seen_row[d] = true
				}
			}
		}

		for col in 0..<GRID {
			seen_col: [GRID + 1]bool = {}
			for row in 0..<GRID {
				d := grid[row][col]
				if d == 0 {
					continue
				}
				testing.expect(t, !seen_col[d], "duplicate in column")
				seen_col[d] = true
			}
		}

		for br in 0..<BOX {
			for bc in 0..<BOX {
				seen_box: [GRID + 1]bool = {}
				for r in br * BOX..<(br + 1) * BOX {
					for c in bc * BOX..<(bc + 1) * BOX {
						d := grid[r][c]
						if d == 0 {
							continue
						}
						testing.expect(t, !seen_box[d], "duplicate in box")
						seen_box[d] = true
					}
				}
			}
		}
	}
	testing.expect_value(t, idx, len(expected))
}

@(test)
test_ui_encrypt_decrypt :: proc(t: ^testing.T) {
	cipher_init()
	set_field(&app.plaintext, "Hello, World!")
	set_field(&app.seed, "12345")
	set_field(&app.ciphertext, "")
	app.has_cipher = false
	app.encoded = ""
	app.decoded = ""

	defer {
		if app.has_cipher {
			delete(app.cipher.grids)
			app.has_cipher = false
		}
		if len(app.encoded) != 0 {
			delete(app.encoded)
			app.encoded = ""
		}
		if len(app.decoded) != 0 {
			delete(app.decoded)
			app.decoded = ""
		}
	}

	do_encrypt()
	testing.expect(t, app.has_cipher, "encrypt did not build a cipher")
	testing.expect(t, len(app.encoded) > 0, "encrypt produced no encoded text")
	testing.expect_value(t, field_string(&app.ciphertext), app.encoded)

	do_decrypt()
	testing.expect_value(t, app.decoded, "HELLOWORLD")
}

@(test)
test_subset_pools :: proc(t: ^testing.T) {
	cipher_init()
	for target in 1..=MAX_VALUE {
		testing.expect(t, pool_len[target] > 0, "missing subset pool")
		for i in 0..<pool_len[target] {
			s := subsets[target][i]
			sum := 0
			seen: [GRID + 1]bool = {}
			for i in 0..<s.count {
				d := s.digits[i]
				testing.expect(t, d >= 1 && d <= GRID, "digit out of range")
				testing.expect(t, !seen[d], "duplicate digit in subset")
				seen[d] = true
				sum += int(d)
			}
			testing.expect_value(t, sum, target)
		}
	}
}

@(test)
test_encrypt_constraints :: proc(t: ^testing.T) {
	cases := []string{
		"A",
		"abc",
		"Hello, World!",
		"ABCDEFGHI",
		"ABCDEFGHIJ",
		"ZZZZZZZZZZZZZZZZZZZZZZZZZZ",
		"AAAAAAAAAAAAAAAAAAAAAAAAAA",
		"The quick brown fox jumps over the lazy dog",
	}
	seeds := []u64{1, 42, 0xDEADBEEF}
	for text in cases {
		expected_bytes := filter_letters(text)
		defer delete(expected_bytes)
		expected := string(expected_bytes)
		for seed in seeds {
			cipher, ok := encrypt(text, seed)
			testing.expect(t, ok, "encryption failed")
			if !ok {
				continue
			}
			check_grid(t, cipher, expected)
			delete(cipher.grids)
		}
	}
}

@(test)
test_round_trip :: proc(t: ^testing.T) {
	cases := []string{
		"a",
		"Cats",
		"sudoku cipher 123!",
		"ABCDEFGHIJKLMNOPQRSTUVWXYZ",
		"z z z z z z z z z z z z z z z z z z z z z z z z z z",
	}
	for text in cases {
		expected_bytes := filter_letters(text)
		defer delete(expected_bytes)
		expected := string(expected_bytes)
		seeds := []u64{7, 12345, 0xABCDEF}
		for seed in seeds {
			cipher, ok := encrypt(text, seed)
			testing.expect(t, ok, "encryption failed")
			if !ok {
				continue
			}
			encoded := serialize(cipher)
			defer delete(encoded)
			decoded, err := deserialize(encoded)
			testing.expect_value(t, err, Deserialize_Error.None)
			if err != .None {
				delete(cipher.grids)
				continue
			}
			plain, good := decrypt(decoded)
			defer delete(plain)
			testing.expect(t, good, "decryption failed")
			testing.expect_value(t, plain, expected)
			delete(cipher.grids)
			delete(decoded.grids)
		}
	}
}

@(test)
test_randomization :: proc(t: ^testing.T) {
	text := "SOME WORDS TO ENCRYPT"
	a, oka := encrypt(text, 1)
	b, okb := encrypt(text, 2)
	testing.expect(t, oka && okb, "encryption failed")
	if oka && okb {
		sa := serialize(a)
		sb := serialize(b)
		defer delete(sa)
		defer delete(sb)
		testing.expect(t, sa != sb, "different seeds produced same output")
	}
	if oka {
		delete(a.grids)
	}
	if okb {
		delete(b.grids)
	}
}

@(test)
test_stress_solver :: proc(t: ^testing.T) {
	rng := init_rng(0xC0FFEE)
	for iteration in 0..<120 {
		n := 1 + rand_int(&rng, 40)
		buf := make([]u8, n)
		defer delete(buf)
		for i in 0..<n {
			buf[i] = u8(value_char(1 + rand_int(&rng, MAX_VALUE)))
		}
		text := string(buf)
		cipher, ok := encrypt(text, next_u64(&rng))
		testing.expect(t, ok, "solver failed on generated input")
		if !ok {
			continue
		}
		check_grid(t, cipher, text)
		delete(cipher.grids)
	}
}

@(test)
test_empty_input :: proc(t: ^testing.T) {
	_, ok := encrypt("123 !!!", 1)
	testing.expect(t, !ok, "non-letter input should fail")
}

@(test)
test_deserialize_errors :: proc(t: ^testing.T) {
	dots := strings_repeat('.', GRID * GRID)
	defer delete(dots)
	xs := strings_repeat('x', GRID * GRID)
	defer delete(xs)
	bad_seed := join_strings("CS1|x|1|", dots)
	defer delete(bad_seed)
	bad_count := join_strings("CS1|1|2|", dots)
	defer delete(bad_count)
	bad_char := join_strings("CS1|1|1|", xs)
	defer delete(bad_char)
	bad := []string{"nope", "CS1|1|1", bad_seed, bad_count, bad_char}
	for s in bad {
		_, err := deserialize(s)
		testing.expect(t, err != .None, "invalid ciphertext accepted")
	}
}

join_strings :: proc(a, b: string, allocator := context.allocator) -> string {
	out := make([]u8, len(a) + len(b), allocator)
	copy(out[:], a)
	copy(out[len(a):], b)
	return string(out)
}

strings_repeat :: proc(ch: u8, n: int, allocator := context.allocator) -> string {
	out := make([]u8, n, allocator)
	for i in 0..<n {
		out[i] = ch
	}
	return string(out)
}
