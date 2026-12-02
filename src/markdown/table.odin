package markdown

// Pipe tables padded by display width, so they read as text without a
// renderer. Spanning cells leave empty cells in the positions they
// cover, and short rows are filled with empty cells.

import "core:strings"
import "core:unicode/utf8"

@(private)
MAX_COLUMN_SPAN :: 100

@(private)
MAX_ROW_SPAN :: 1000

Table_Cell :: struct {
	text:        string, // inline Markdown, "|" already escaped
	column_span: int,
	row_span:    int,
}

Table_Row :: struct {
	cells: [dynamic]Table_Cell,
}

// Places the cells of every row on a grid, honouring spans.
layout_table :: proc(rows: []Table_Row, allocator := context.allocator) -> [][]string {
	grid := make([dynamic][dynamic]string, len(rows), allocator)
	for row_index in 0 ..< len(rows) {
		grid[row_index] = make([dynamic]string, allocator)
	}
	occupied := make(map[[2]int]bool, allocator)
	defer delete(occupied)
	for row, row_index in rows {
		column := 0
		for cell in row.cells {
			for occupied[{row_index, column}] {
				column += 1
			}
			column_span := clamp(cell.column_span, 1, MAX_COLUMN_SPAN)
			row_span := clamp(cell.row_span, 1, min(MAX_ROW_SPAN, len(rows) - row_index))
			for row_offset in 0 ..< row_span {
				for column_offset in 0 ..< column_span {
					occupied[{row_index + row_offset, column + column_offset}] = true
				}
			}
			set_grid_cell(&grid[row_index], column, cell.text)
			column += column_span
		}
	}
	width := 0
	for position in occupied {
		width = max(width, position[1] + 1)
	}
	result := make([][]string, len(rows), allocator)
	for row_index in 0 ..< len(rows) {
		for len(grid[row_index]) < width {
			append(&grid[row_index], "")
		}
		result[row_index] = grid[row_index][:]
	}
	return result
}

@(private)
set_grid_cell :: proc(row: ^[dynamic]string, column: int, text: string) {
	for len(row) <= column {
		append(row, "")
	}
	row[column] = text
}

// Width in terminal columns: wide characters count two, combining
// characters none.
display_width :: proc(text: string) -> int {
	_, _, width := utf8.grapheme_count(text)
	return width
}

// The first row is the header row.
render_table :: proc(grid: [][]string, allocator := context.allocator) -> []string {
	if len(grid) == 0 || len(grid[0]) == 0 {
		return nil
	}
	column_count := len(grid[0])
	widths := make([]int, column_count, allocator)
	for row in grid {
		for text, column in row {
			widths[column] = max(widths[column], display_width(text), 1)
		}
	}
	lines := make([dynamic]string, allocator)
	append(&lines, render_row(grid[0], widths, allocator))
	separator := strings.builder_make(allocator)
	strings.write_byte(&separator, '|')
	for width in widths {
		for _ in 0 ..< width + 2 {
			strings.write_byte(&separator, '-')
		}
		strings.write_byte(&separator, '|')
	}
	append(&lines, strings.to_string(separator))
	for row in grid[1:] {
		append(&lines, render_row(row, widths, allocator))
	}
	return lines[:]
}

@(private)
render_row :: proc(row: []string, widths: []int, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	strings.write_byte(&builder, '|')
	for text, column in row {
		strings.write_byte(&builder, ' ')
		strings.write_string(&builder, text)
		for _ in display_width(text) ..< widths[column] {
			strings.write_byte(&builder, ' ')
		}
		strings.write_string(&builder, " |")
	}
	return strings.to_string(builder)
}

escape_cell :: proc(text: string, allocator := context.allocator) -> string {
	escaped, _ := strings.replace_all(text, "|", "\\|", allocator)
	return escaped
}
