package main

import "core:fmt"
import "core:strconv"
import "core:strings"
@(require) import "core:c"
@(require) import rl "vendor:raylib"

WIN_W :: 1280
WIN_H :: 800
MAX_TEXT :: 4096
CELL :: 40

Text_Field :: struct {
	buf:         [MAX_TEXT]u8,
	len:         int,
	cursor:      int,
	rec:         rl.Rectangle,
	active:      bool,
	digits_only: bool,
}

Button :: struct {
	rec:   rl.Rectangle,
	label: cstring,
}

app: struct {
	plaintext:  Text_Field,
	ciphertext: Text_Field,
	seed:       Text_Field,

	encrypt_btn: Button,
	decrypt_btn: Button,
	clear_btn:   Button,
	copy_btn:    Button,
	prev_btn:    Button,
	next_btn:    Button,

	cipher:       Cipher,
	has_cipher:   bool,
	encoded:      string,
	decoded:      string,
	status_buf:   [MAX_TEXT]u8,
	status:       string,
	status_color: rl.Color,
	page:         int,
}

main :: proc() {
	rl.InitWindow(WIN_W, WIN_H, "Sudoku Cipher")
	defer rl.CloseWindow()
	rl.SetTargetFPS(60)
	cipher_init()

	app.plaintext = Text_Field{rec = rl.Rectangle{40, 100, 700, 40}}
	app.ciphertext = Text_Field{rec = rl.Rectangle{40, 165, 990, 40}}
	app.seed = Text_Field{rec = rl.Rectangle{760, 100, 170, 40}, digits_only = true}

	app.encrypt_btn = Button{rec = rl.Rectangle{950, 100, 130, 40}, label = "Encrypt"}
	app.decrypt_btn = Button{rec = rl.Rectangle{1090, 100, 150, 40}, label = "Decrypt"}
	app.copy_btn = Button{rec = rl.Rectangle{1045, 165, 90, 40}, label = "Copy"}
	app.clear_btn = Button{rec = rl.Rectangle{1145, 165, 95, 40}, label = "Clear"}
	app.prev_btn = Button{rec = rl.Rectangle{1180, 270, 40, 40}, label = "<"}
	app.next_btn = Button{rec = rl.Rectangle{1180, 320, 40, 40}, label = ">"}

	seed := u64(rl.GetTime() * 1000000)
	seed_buf: [32]u8
	seed_str := fmt.bprintf(seed_buf[:len(seed_buf) - 1], "%d", seed)
	set_field(&app.seed, seed_str)
	app.status_color = rl.LIGHTGRAY
	set_status("Type a message and press Encrypt.", rl.LIGHTGRAY)

	for !rl.WindowShouldClose() {
		handle_input()
		draw()
	}
}

set_field :: proc(f: ^Text_Field, text: string) {
	n := len(text)
	if n > MAX_TEXT - 1 {
		n = MAX_TEXT - 1
	}
	copy(f.buf[:n], text[:n])
	f.len = n
	f.cursor = n
	f.buf[n] = 0
}

field_string :: proc(f: ^Text_Field) -> string {
	return string(f.buf[:f.len])
}

field_cstring :: proc(f: ^Text_Field) -> cstring {
	return cstring(&f.buf[0])
}

insert_char :: proc(f: ^Text_Field, ch: u8) {
	if f.len >= MAX_TEXT - 1 {
		return
	}
	if f.cursor < f.len {
		for i := f.len; i > f.cursor; i -= 1 {
			f.buf[i] = f.buf[i - 1]
		}
	}
	f.buf[f.cursor] = ch
	f.len += 1
	f.cursor += 1
	f.buf[f.len] = 0
}

backspace :: proc(f: ^Text_Field) {
	if f.cursor == 0 {
		return
	}
	for i := f.cursor - 1; i < f.len - 1; i += 1 {
		f.buf[i] = f.buf[i + 1]
	}
	f.len -= 1
	f.cursor -= 1
	f.buf[f.len] = 0
}

delete_char :: proc(f: ^Text_Field) {
	if f.cursor >= f.len {
		return
	}
	for i := f.cursor; i < f.len - 1; i += 1 {
		f.buf[i] = f.buf[i + 1]
	}
	f.len -= 1
	f.buf[f.len] = 0
}

handle_field_input :: proc(f: ^Text_Field) {
	for {
		ch := rl.GetCharPressed()
		if ch == 0 {
			break
		}
		if ch < 32 || ch > 126 {
			continue
		}
		if f.digits_only && (ch < '0' || ch > '9') {
			continue
		}
		insert_char(f, u8(ch))
	}
	if rl.IsKeyPressed(.BACKSPACE) {
		backspace(f)
	}
	if rl.IsKeyPressed(.DELETE) {
		delete_char(f)
	}
	if rl.IsKeyPressed(.LEFT) && f.cursor > 0 {
		f.cursor -= 1
	}
	if rl.IsKeyPressed(.RIGHT) && f.cursor < f.len {
		f.cursor += 1
	}
	if rl.IsKeyPressed(.HOME) {
		f.cursor = 0
	}
	if rl.IsKeyPressed(.END) {
		f.cursor = f.len
	}
}

set_status :: proc(msg: string, color: rl.Color) {
	n := len(msg)
	if n > MAX_TEXT - 1 {
		n = MAX_TEXT - 1
	}
	copy(app.status_buf[:n], msg[:n])
	app.status_buf[n] = 0
	app.status = string(app.status_buf[:n])
	app.status_color = color
}

count_letters :: proc(s: string) -> int {
	n := 0
	for ch in s {
		if char_value(ch) != 0 {
			n += 1
		}
	}
	return n
}

do_encrypt :: proc() {
	if app.has_cipher {
		delete(app.cipher.grids)
		app.has_cipher = false
	}
	if len(app.encoded) != 0 {
		delete(app.encoded)
		app.encoded = ""
	}

	seed_text := field_string(&app.seed)
	seed: u64 = 0
	if len(seed_text) == 0 {
		seed = u64(rl.GetTime() * 1000000)
		buf: [32]u8
		s := fmt.bprintf(buf[:len(buf) - 1], "%d", seed)
		set_field(&app.seed, s)
	} else {
		parsed, ok := strconv.parse_u64(seed_text, 10)
		if !ok {
			set_status("Seed must be a number.", rl.RED)
			return
		}
		seed = parsed
	}

	cipher, ok := encrypt(field_string(&app.plaintext), seed)
	if !ok {
		set_status("Enter at least one letter (A-Z).", rl.RED)
		return
	}
	app.cipher = cipher
	app.has_cipher = true
	app.encoded = serialize(cipher)
	set_field(&app.ciphertext, app.encoded)
	app.page = 0

	msg_buf: [128]u8
	msg := fmt.bprintf(msg_buf[:len(msg_buf) - 1], "Encrypted %d letters into %d sudoku grid(s).", count_letters(field_string(&app.plaintext)), len(cipher.grids))
	set_status(msg, rl.GREEN)
}

do_decrypt :: proc() {
	cipher, err := deserialize(field_string(&app.ciphertext))
	if err != .None {
		set_status("Invalid ciphertext — expected CS1|seed|grids|... format.", rl.RED)
		return
	}
	defer delete(cipher.grids)

	plain, ok := decrypt(cipher)
	if !ok {
		delete(plain)
		set_status("Invalid ciphertext: row sum is not a letter.", rl.RED)
		return
	}
	if len(app.decoded) != 0 {
		delete(app.decoded)
	}
	app.decoded = plain
	set_status("Decrypted message is shown below.", rl.GREEN)
}

do_clear :: proc() {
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
	set_field(&app.plaintext, "")
	set_field(&app.ciphertext, "")
	app.page = 0
	set_status("Cleared.", rl.LIGHTGRAY)
}

do_copy :: proc() {
	if len(field_string(&app.ciphertext)) == 0 {
		set_status("Nothing to copy.", rl.RED)
		return
	}
	rl.SetClipboardText(field_cstring(&app.ciphertext))
	set_status("Ciphertext copied to clipboard.", rl.GREEN)
}

handle_input :: proc() {
	mouse := rl.GetMousePosition()
	if rl.IsMouseButtonPressed(.LEFT) {
		app.plaintext.active = rl.CheckCollisionPointRec(mouse, app.plaintext.rec)
		app.ciphertext.active = rl.CheckCollisionPointRec(mouse, app.ciphertext.rec)
		app.seed.active = rl.CheckCollisionPointRec(mouse, app.seed.rec)

		if rl.CheckCollisionPointRec(mouse, app.encrypt_btn.rec) {
			do_encrypt()
		} else if rl.CheckCollisionPointRec(mouse, app.decrypt_btn.rec) {
			do_decrypt()
		} else if rl.CheckCollisionPointRec(mouse, app.clear_btn.rec) {
			do_clear()
		} else if rl.CheckCollisionPointRec(mouse, app.copy_btn.rec) {
			do_copy()
		} else if rl.CheckCollisionPointRec(mouse, app.prev_btn.rec) {
			if app.page > 0 {
				app.page -= 1
			}
		} else if rl.CheckCollisionPointRec(mouse, app.next_btn.rec) {
			if app.has_cipher && app.page < (len(app.cipher.grids) - 1) / 2 {
				app.page += 1
			}
		}
	}

	if app.plaintext.active {
		handle_field_input(&app.plaintext)
		if rl.IsKeyPressed(.ENTER) {
			do_encrypt()
		}
	} else if app.ciphertext.active {
		handle_field_input(&app.ciphertext)
		if rl.IsKeyPressed(.ENTER) {
			do_decrypt()
		}
	} else if app.seed.active {
		handle_field_input(&app.seed)
		if rl.IsKeyPressed(.ENTER) {
			do_encrypt()
		}
	}
}

format_buf :: proc(buf: []u8, format: string, args: ..any) -> cstring {
	s := fmt.bprintf(buf[:len(buf) - 1], format, ..args)
	buf[len(s)] = 0
	return cstring(&buf[0])
}

draw_button :: proc(b: Button, mouse: rl.Vector2) {
	hover := rl.CheckCollisionPointRec(mouse, b.rec)
	base := rl.Color{40, 44, 60, 255}
	if hover {
		base = rl.Color{58, 64, 88, 255}
	}
	rl.DrawRectangleRec(b.rec, base)
	rl.DrawRectangleLinesEx(b.rec, 1, hover ? rl.SKYBLUE : rl.Color{90, 96, 120, 255})
	w := rl.MeasureText(b.label, 15)
	rl.DrawText(b.label, c.int(b.rec.x) + (c.int(b.rec.width) - w) / 2, c.int(b.rec.y) + 11, 15, rl.WHITE)
}

draw_field :: proc(f: ^Text_Field, mouse: rl.Vector2) {
	hover := rl.CheckCollisionPointRec(mouse, f.rec)
	bg := rl.Color{28, 30, 42, 255}
	if f.active {
		bg = rl.Color{36, 42, 62, 255}
	}
	rl.DrawRectangleRec(f.rec, bg)
	edge := rl.Color{90, 96, 120, 255}
	if f.active {
		edge = rl.SKYBLUE
	} else if hover {
		edge = rl.GRAY
	}
	rl.DrawRectangleLinesEx(f.rec, 1.5, edge)
	rl.DrawText(field_cstring(f), c.int(f.rec.x) + 8, c.int(f.rec.y) + 11, 16, rl.WHITE)

	if f.active && int(rl.GetTime() * 2) % 2 == 0 {
		saved := f.buf[f.cursor]
		f.buf[f.cursor] = 0
		w := rl.MeasureText(cstring(&f.buf[0]), 16)
		f.buf[f.cursor] = saved
		x := c.int(f.rec.x) + 8 + w
		rl.DrawLine(x, c.int(f.rec.y) + 8, x, c.int(f.rec.y) + 32, rl.SKYBLUE)
	}
}

draw_grid :: proc(grid: Grid, x, y: c.int) {
	for row in 0..<GRID {
		sum := row_sum(grid, row)
		if sum > 0 {
			label_buf: [32]u8
			label := format_buf(label_buf[:], "%c  (%d)", value_char(sum), sum)
			rl.DrawText(label, x - 72, y + c.int(row * CELL) + 12, 13, rl.LIGHTGRAY)
		}
		for col in 0..<GRID {
			d := grid[row][col]
			rx := x + c.int(col * CELL)
			ry := y + c.int(row * CELL)
			fill := rl.Color{32, 35, 48, 255}
			if d != 0 {
				fill = rl.Color{44, 62, 92, 255}
			}
			rl.DrawRectangle(rx, ry, CELL - 1, CELL - 1, fill)
			rl.DrawRectangleLines(rx, ry, CELL - 1, CELL - 1, rl.Color{70, 75, 96, 255})
			if d != 0 {
				digit: [2]u8 = {'0' + d, 0}
				w := rl.MeasureText(cstring(&digit[0]), 22)
				rl.DrawText(cstring(&digit[0]), rx + (CELL - 1 - w) / 2, ry + 8, 22, rl.RAYWHITE)
			}
		}
	}

	for i in 0..=3 {
		p := x + c.int(i * 3 * CELL)
		rl.DrawLineEx(rl.Vector2{f32(p), f32(y)}, rl.Vector2{f32(p), f32(y + GRID * CELL)}, 2, rl.Color{130, 140, 170, 255})
		q := y + c.int(i * 3 * CELL)
		rl.DrawLineEx(rl.Vector2{f32(x), f32(q)}, rl.Vector2{f32(x + GRID * CELL), f32(q)}, 2, rl.Color{130, 140, 170, 255})
	}
}

draw_wrapped :: proc(text: string, x, y: c.int, max_w: c.int, font: c.int, max_lines: int, color: rl.Color) {
	line: [600]u8
	line_len := 0
	lines := 0
	yy := y
	for i := 0; i < len(text); i += 1 {
		ch := text[i]
		if line_len > 0 {
			probe: [601]u8
			copy(probe[:line_len], line[:line_len])
			probe[line_len] = ch
			probe[line_len + 1] = 0
			if rl.MeasureText(cstring(&probe[0]), font) > max_w {
				line[line_len] = 0
				rl.DrawText(cstring(&line[0]), x, yy, font, color)
				yy += font + 4
				lines += 1
				if lines >= max_lines {
					return
				}
				line_len = 0
			}
		}
		if line_len < len(line) - 1 {
			line[line_len] = ch
			line_len += 1
		}
	}
	if line_len > 0 {
		line[line_len] = 0
		rl.DrawText(cstring(&line[0]), x, yy, font, color)
	}
}

draw :: proc() {
	mouse := rl.GetMousePosition()
	rl.BeginDrawing()
	rl.ClearBackground(rl.Color{18, 20, 28, 255})

	rl.DrawText("SUDOKU CIPHER", 40, 22, 28, rl.RAYWHITE)
	rl.DrawText("Each letter becomes a sudoku row: distinct digits 1-9 summing to A=1 ... Z=26.", 40, 58, 14, rl.GRAY)

	rl.DrawText("PLAINTEXT", 40, 80, 13, rl.SKYBLUE)
	rl.DrawText("SEED", 760, 80, 13, rl.SKYBLUE)
	rl.DrawText("CIPHERTEXT (editable — paste one here and press Decrypt)", 40, 145, 13, rl.SKYBLUE)

	draw_field(&app.plaintext, mouse)
	draw_field(&app.seed, mouse)
	draw_field(&app.ciphertext, mouse)
	draw_button(app.encrypt_btn, mouse)
	draw_button(app.decrypt_btn, mouse)
	draw_button(app.copy_btn, mouse)
	draw_button(app.clear_btn, mouse)

	rl.DrawText(cstring(&app.status_buf[0]), 40, 218, 15, app.status_color)
	rl.DrawLine(40, 245, WIN_W - 40, 245, rl.Color{60, 64, 84, 255})

	if app.has_cipher {
		n := len(app.cipher.grids)
		first := app.page * 2
		shown := 2
		if n - first < shown {
			shown = n - first
		}
		grid_buf: [64]u8
		page_buf: [64]u8
		rl.DrawText(format_buf(grid_buf[:], "GRID %d-%d OF %d", first + 1, first + shown, n), 110, 260, 14, rl.SKYBLUE)
		rl.DrawText(format_buf(page_buf[:], "PAGE %d / %d", app.page + 1, (n + 1) / 2), 1090, 265, 13, rl.GRAY)
		draw_button(app.prev_btn, mouse)
		draw_button(app.next_btn, mouse)

		for i := 0; i < shown; i += 1 {
			gx := c.int(110 + i * 470)
			draw_grid(app.cipher.grids[first + i], gx, 300)
		}
	} else {
		rl.DrawText("No ciphertext yet — enter a message and press Encrypt.", 110, 300, 16, rl.GRAY)
	}

	rl.DrawLine(40, 690, WIN_W - 40, 690, rl.Color{60, 64, 84, 255})
	rl.DrawText("DECRYPTED TEXT", 40, 705, 13, rl.SKYBLUE)
	if len(app.decoded) != 0 {
		draw_wrapped(app.decoded, 40, 730, WIN_W - 80, 18, 3, rl.RAYWHITE)
	} else {
		rl.DrawText("(press Decrypt to recover a message)", 40, 730, 16, rl.GRAY)
	}

	rl.EndDrawing()
}
