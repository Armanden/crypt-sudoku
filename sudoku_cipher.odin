package main

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:sync"

GRID :: 9
MAX_VALUE :: 26
BOX :: 3

Grid :: [GRID][GRID]u8

Cipher :: struct {
	seed:  u64,
	grids: []Grid,
}

RNG :: struct {
	state: u64,
}

Subset :: struct {
	digits: [GRID]u8,
	count:  int,
}

MAX_SUBSETS :: 32

subsets: [MAX_VALUE + 1][MAX_SUBSETS]Subset = {}
pool_len: [MAX_VALUE + 1]int = {}
initialized: bool = false
init_mutex: sync.Mutex

cipher_init :: proc() {
	sync.mutex_lock(&init_mutex)
	defer sync.mutex_unlock(&init_mutex)
	if initialized {
		return
	}
	for mask in 0..<(1 << GRID) {
		sum := 0
		count := 0
		digits: [GRID]u8 = {}
		for d in 0..<GRID {
			if (mask & (1 << uint(d))) != 0 {
				digits[count] = u8(d + 1)
				count += 1
				sum += d + 1
			}
		}
		if sum >= 1 && sum <= MAX_VALUE {
			idx := pool_len[sum]
			subsets[sum][idx] = Subset{digits = digits, count = count}
			pool_len[sum] = idx + 1
		}
	}
	initialized = true
}

init_rng :: proc(seed: u64) -> RNG {
	s := seed
	if s == 0 {
		s = 0x9E3779B97F4A7C15
	}
	r := RNG{state = s}
	_ = next_u64(&r)
	_ = next_u64(&r)
	return r
}

next_u64 :: proc(r: ^RNG) -> u64 {
	r.state += 0x9E3779B97F4A7C15
	x := r.state
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}

rand_int :: proc(r: ^RNG, n: int) -> int {
	return int(next_u64(r) % u64(n))
}

shuffle :: proc(r: ^RNG, a: []int) {
	for i := len(a) - 1; i > 0; i -= 1 {
		j := rand_int(r, i + 1)
		a[i], a[j] = a[j], a[i]
	}
}

shuffle_digits :: proc(r: ^RNG, a: []u8, n: int) {
	for i := n - 1; i > 0; i -= 1 {
		j := rand_int(r, i + 1)
		a[i], a[j] = a[j], a[i]
	}
}

char_value :: proc(ch: rune) -> int {
	switch {
	case ch >= 'a' && ch <= 'z':
		return int(ch - 'a') + 1
	case ch >= 'A' && ch <= 'Z':
		return int(ch - 'A') + 1
	case:
		return 0
	}
}

value_char :: proc(value: int) -> rune {
	return rune('A' + value - 1)
}

encrypt :: proc(text: string, seed: u64, allocator := context.allocator) -> (cipher: Cipher, ok: bool) {
	cipher_init()

	values: [dynamic]int = {}
	defer delete(values)
	for ch in text {
		if v := char_value(ch); v != 0 {
			append(&values, v)
		}
	}
	if len(values) == 0 {
		return {}, false
	}

	rng := init_rng(seed)
	count := (len(values) + GRID - 1) / GRID
	cipher = Cipher{seed = seed, grids = make([]Grid, count, allocator)}

	for c in 0..<count {
		targets: [GRID]int = {}
		for row in 0..<GRID {
			idx := c * GRID + row
			if idx < len(values) {
				targets[row] = values[idx]
			}
		}
		grid, solved := solve_grid(&rng, targets)
		if !solved {
			return {}, false
		}
		cipher.grids[c] = grid
	}
	return cipher, true
}

solve_grid :: proc(r: ^RNG, targets: [GRID]int) -> (grid: Grid, ok: bool) {
	for attempt in 0..<600 {
		grid = {}
		if solve_attempt(r, targets, &grid) {
			return grid, true
		}
	}
	return {}, false
}

solve_attempt :: proc(r: ^RNG, targets: [GRID]int, grid: ^Grid) -> bool {
	chosen: [GRID]Subset = {}
	orders: [GRID][GRID]int = {}
	row_order: [GRID]int = {}
	row_count := 0

	for row in 0..<GRID {
		if targets[row] == 0 {
			continue
		}
		n := pool_len[targets[row]]
		if n == 0 {
			return false
		}
		s := subsets[targets[row]][rand_int(r, n)]
		shuffle_digits(r, s.digits[:], s.count)
		chosen[row] = s
		for c in 0..<GRID {
			orders[row][c] = c
		}
		shuffle(r, orders[row][:])
		row_order[row_count] = row
		row_count += 1
	}

	shuffle(r, row_order[:row_count])
	for i := 1; i < row_count; i += 1 {
		key := row_order[i]
		j := i - 1
		for j >= 0 && chosen[row_order[j]].count < chosen[key].count {
			row_order[j + 1] = row_order[j]
			j -= 1
		}
		row_order[j + 1] = key
	}

	return place_rows(grid, chosen, orders, row_order[:row_count], 0)
}

place_rows :: proc(grid: ^Grid, chosen: [GRID]Subset, orders: [GRID][GRID]int, row_order: []int, idx: int) -> bool {
	if idx == len(row_order) {
		return true
	}
	row := row_order[idx]
	return place_digits(grid, chosen, orders, row_order, idx, row, 0)
}

place_digits :: proc(grid: ^Grid, chosen: [GRID]Subset, orders: [GRID][GRID]int, row_order: []int, idx, row, k: int) -> bool {
	if k == chosen[row].count {
		return place_rows(grid, chosen, orders, row_order, idx + 1)
	}
	digit := chosen[row].digits[k]
	for pos in 0..<GRID {
		col := orders[row][pos]
		if grid[row][col] != 0 {
			continue
		}
		if column_has(grid, col, digit) || box_has(grid, row, col, digit) {
			continue
		}
		grid[row][col] = digit
		if place_digits(grid, chosen, orders, row_order, idx, row, k + 1) {
			return true
		}
		grid[row][col] = 0
	}
	return false
}

column_has :: proc(grid: ^Grid, col: int, digit: u8) -> bool {
	for row in 0..<GRID {
		if grid[row][col] == digit {
			return true
		}
	}
	return false
}

box_has :: proc(grid: ^Grid, row, col: int, digit: u8) -> bool {
	br := (row / BOX) * BOX
	bc := (col / BOX) * BOX
	for r in br..<br + BOX {
		for c in bc..<bc + BOX {
			if grid[r][c] == digit {
				return true
			}
		}
	}
	return false
}

serialize :: proc(cipher: Cipher, allocator := context.allocator) -> string {
	sb: strings.Builder = {}
	defer strings.builder_destroy(&sb)
	fmt.sbprintf(&sb, "CS1|%d|%d", cipher.seed, len(cipher.grids))
	for grid in cipher.grids {
		strings.write_rune(&sb, '|')
		for row in 0..<GRID {
			for col in 0..<GRID {
				d := grid[row][col]
				if d == 0 {
					strings.write_rune(&sb, '.')
				} else {
					strings.write_rune(&sb, rune('0' + d))
				}
			}
		}
	}
	result := strings.clone(strings.to_string(sb))
	strings.builder_destroy(&sb)
	return result
}

Deserialize_Error :: enum {
	None,
	Bad_Header,
	Bad_Count,
	Bad_Length,
	Bad_Char,
}

deserialize :: proc(s: string, allocator := context.allocator) -> (cipher: Cipher, err: Deserialize_Error) {
	fields, split_err := strings.split(s, "|", allocator)
	defer delete(fields)
	if split_err != nil || len(fields) < 3 || fields[0] != "CS1" {
		return {}, .Bad_Header
	}

	seed, seed_ok := strconv.parse_u64(fields[1])
	count, count_ok := strconv.parse_int(fields[2], 10)
	if !seed_ok || !count_ok || count < 1 || count > 1000 || len(fields) != 3 + count {
		return {}, .Bad_Count
	}

	cipher = Cipher{seed = seed, grids = make([]Grid, count, allocator)}
	for c in 0..<count {
		chunk := fields[3 + c]
		if len(chunk) != GRID * GRID {
			delete(cipher.grids)
			return {}, .Bad_Length
		}
		for row in 0..<GRID {
			for col in 0..<GRID {
				ch := chunk[row * GRID + col]
				switch {
				case ch == '.':
					cipher.grids[c][row][col] = 0
				case ch >= '1' && ch <= '9':
					cipher.grids[c][row][col] = ch - '0'
				case:
					delete(cipher.grids)
					return {}, .Bad_Char
				}
			}
		}
	}
	return cipher, .None
}

decrypt :: proc(cipher: Cipher, allocator := context.allocator) -> (text: string, ok: bool) {
	sb: strings.Builder = {}
	defer strings.builder_destroy(&sb)
	for grid in cipher.grids {
		for row in 0..<GRID {
			sum := 0
			for col in 0..<GRID {
				sum += int(grid[row][col])
			}
			if sum == 0 {
				continue
			}
			if sum < 1 || sum > MAX_VALUE {
				return "", false
			}
			strings.write_rune(&sb, value_char(sum))
		}
	}
	result := strings.clone(strings.to_string(sb))
	strings.builder_destroy(&sb)
	return result, true
}

row_sum :: proc(grid: Grid, row: int) -> int {
	sum := 0
	for col in 0..<GRID {
		sum += int(grid[row][col])
	}
	return sum
}
