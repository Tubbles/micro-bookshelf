package zip

// A raw deflate decoder (RFC 1951) in the style of zlib's puff.c: bit
// by bit Huffman decoding, small and easy to check. core:compress/zlib
// was the first choice, but on truncated input it stops on an assertion
// in its bit reader or keeps producing output up to its 4 GiB buffer
// limit, and an archive must never crash the importer. Here every read
// is checked and the output never grows past the size the central
// directory declares.

@(private)
MAX_CODE_BITS :: 15

@(private)
MAX_LITERAL_CODES :: 286

@(private)
MAX_DISTANCE_CODES :: 30

@(private)
FIXED_LITERAL_CODES :: 288

@(private)
LENGTH_BASE := [29]int{3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258}

@(private)
LENGTH_EXTRA := [29]uint{0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0}

@(private)
DISTANCE_BASE := [30]int{1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577}

@(private)
DISTANCE_EXTRA := [30]uint{0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13}

// The order in which a dynamic block lists the code length code lengths.
@(private)
CODE_LENGTH_ORDER := [19]int{16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15}

@(private)
Bit_Reader :: struct {
	input:    []byte,
	position: int,
	buffer:   u64,
	count:    uint, // bits held in buffer, always below 8 between reads
}

// Canonical Huffman code: how many codes there are of each length, and
// the symbols ordered by code.
@(private)
Huffman :: struct {
	counts:  [MAX_CODE_BITS + 1]u16,
	symbols: [FIXED_LITERAL_CODES]u16,
}

@(private)
Inflater :: struct {
	reader: Bit_Reader,
	output: [dynamic]byte,
	limit:  int,
}

// Decodes a raw deflate stream that must expand to exactly
// `expected_size` bytes.
inflate :: proc(input: []byte, expected_size: int, allocator := context.allocator) -> (output: []byte, ok: bool) {
	inflater := Inflater {
		reader = Bit_Reader{input = input},
		output = make([dynamic]byte, 0, initial_capacity(len(input), expected_size), allocator),
		limit  = expected_size,
	}
	if !inflate_blocks(&inflater) || len(inflater.output) != expected_size {
		delete(inflater.output)
		return nil, false
	}
	return inflater.output[:], true
}

// The declared size is only a claim, so the buffer starts small and
// grows with what the stream really produces.
@(private)
initial_capacity :: proc(input_length: int, expected_size: int) -> int {
	return max(0, min(expected_size, 4 * input_length + 4096))
}

@(private)
inflate_blocks :: proc(inflater: ^Inflater) -> bool {
	for {
		last, last_ok := read_bits(&inflater.reader, 1)
		block_type, type_ok := read_bits(&inflater.reader, 2)
		if !last_ok || !type_ok {
			return false
		}
		block_ok := false
		switch block_type {
		case 0:
			block_ok = inflate_stored(inflater)
		case 1:
			block_ok = inflate_fixed(inflater)
		case 2:
			block_ok = inflate_dynamic(inflater)
		}
		if !block_ok {
			return false
		}
		if last == 1 {
			return true
		}
	}
}

@(private)
read_bits :: proc(reader: ^Bit_Reader, count: uint) -> (value: int, ok: bool) {
	for reader.count < count {
		if reader.position >= len(reader.input) {
			return 0, false
		}
		reader.buffer |= u64(reader.input[reader.position]) << reader.count
		reader.position += 1
		reader.count += 8
	}
	value = int(reader.buffer & ((u64(1) << count) - 1))
	reader.buffer >>= count
	reader.count -= count
	return value, true
}

@(private)
inflate_stored :: proc(inflater: ^Inflater) -> bool {
	reader := &inflater.reader
	// The bits left in the buffer belong to the current byte, which a
	// stored block skips.
	reader.buffer = 0
	reader.count = 0
	if len(reader.input) - reader.position < 4 {
		return false
	}
	header := reader.input[reader.position:][:4]
	length := int(header[0]) | int(header[1]) << 8
	complement := int(header[2]) | int(header[3]) << 8
	reader.position += 4
	if length != (~complement & 0xffff) {
		return false
	}
	if len(reader.input) - reader.position < length || inflater.limit - len(inflater.output) < length {
		return false
	}
	append(&inflater.output, ..reader.input[reader.position:][:length])
	reader.position += length
	return true
}

// Returns the number of unused codes: negative when the lengths ask for
// more codes than exist, positive when the code is incomplete.
@(private)
build_huffman :: proc(huffman: ^Huffman, lengths: []u8) -> int {
	huffman.counts = {}
	for length in lengths {
		huffman.counts[length] += 1
	}
	if int(huffman.counts[0]) == len(lengths) {
		return 0
	}
	left := 1
	for length in 1 ..= MAX_CODE_BITS {
		left = left * 2 - int(huffman.counts[length])
		if left < 0 {
			return left
		}
	}
	offsets: [MAX_CODE_BITS + 1]int
	for length in 1 ..< MAX_CODE_BITS {
		offsets[length + 1] = offsets[length] + int(huffman.counts[length])
	}
	for length, symbol in lengths {
		if length != 0 {
			huffman.symbols[offsets[length]] = u16(symbol)
			offsets[length] += 1
		}
	}
	return left
}

@(private)
decode_symbol :: proc(reader: ^Bit_Reader, huffman: ^Huffman) -> (symbol: int, ok: bool) {
	code, first, index := 0, 0, 0
	for length in 1 ..= MAX_CODE_BITS {
		bit := read_bits(reader, 1) or_return
		code |= bit
		count := int(huffman.counts[length])
		if code - count < first {
			return int(huffman.symbols[index + code - first]), true
		}
		index += count
		first = (first + count) * 2
		code *= 2
	}
	return 0, false
}

@(private)
inflate_codes :: proc(inflater: ^Inflater, literals: ^Huffman, distances: ^Huffman) -> bool {
	reader := &inflater.reader
	for {
		symbol, symbol_ok := decode_symbol(reader, literals)
		if !symbol_ok {
			return false
		}
		if symbol < 256 {
			if len(inflater.output) >= inflater.limit {
				return false
			}
			append(&inflater.output, u8(symbol))
			continue
		}
		if symbol == 256 {
			return true
		}
		if !copy_match(inflater, symbol - 257, distances) {
			return false
		}
	}
}

@(private)
copy_match :: proc(inflater: ^Inflater, length_symbol: int, distances: ^Huffman) -> bool {
	reader := &inflater.reader
	if length_symbol >= len(LENGTH_BASE) {
		return false
	}
	length_extra, length_ok := read_bits(reader, LENGTH_EXTRA[length_symbol])
	distance_symbol, distance_symbol_ok := decode_symbol(reader, distances)
	if !length_ok || !distance_symbol_ok || distance_symbol >= len(DISTANCE_BASE) {
		return false
	}
	distance_extra, distance_ok := read_bits(reader, DISTANCE_EXTRA[distance_symbol])
	if !distance_ok {
		return false
	}
	length := LENGTH_BASE[length_symbol] + length_extra
	distance := DISTANCE_BASE[distance_symbol] + distance_extra
	if distance > len(inflater.output) || inflater.limit - len(inflater.output) < length {
		return false
	}
	for _ in 0 ..< length {
		append(&inflater.output, inflater.output[len(inflater.output) - distance])
	}
	return true
}

@(private)
inflate_fixed :: proc(inflater: ^Inflater) -> bool {
	lengths: [FIXED_LITERAL_CODES + MAX_DISTANCE_CODES]u8
	for index in 0 ..< FIXED_LITERAL_CODES {
		switch {
		case index < 144:
			lengths[index] = 8
		case index < 256:
			lengths[index] = 9
		case index < 280:
			lengths[index] = 7
		case:
			lengths[index] = 8
		}
	}
	for index in 0 ..< MAX_DISTANCE_CODES {
		lengths[FIXED_LITERAL_CODES + index] = 5
	}
	literals, distances: Huffman
	build_huffman(&literals, lengths[:FIXED_LITERAL_CODES])
	build_huffman(&distances, lengths[FIXED_LITERAL_CODES:])
	return inflate_codes(inflater, &literals, &distances)
}

@(private)
inflate_dynamic :: proc(inflater: ^Inflater) -> bool {
	reader := &inflater.reader
	literal_count, literal_ok := read_bits(reader, 5)
	distance_count, distance_ok := read_bits(reader, 5)
	code_count, code_ok := read_bits(reader, 4)
	if !literal_ok || !distance_ok || !code_ok {
		return false
	}
	literal_count += 257
	distance_count += 1
	code_count += 4
	if literal_count > MAX_LITERAL_CODES || distance_count > MAX_DISTANCE_CODES {
		return false
	}

	code_lengths: [19]u8
	for index in 0 ..< code_count {
		length := read_bits(reader, 3) or_else -1
		if length < 0 {
			return false
		}
		code_lengths[CODE_LENGTH_ORDER[index]] = u8(length)
	}
	code_length_code: Huffman
	if build_huffman(&code_length_code, code_lengths[:]) != 0 {
		return false
	}

	lengths: [MAX_LITERAL_CODES + MAX_DISTANCE_CODES]u8
	total := literal_count + distance_count
	if !read_code_lengths(reader, &code_length_code, lengths[:total]) || lengths[256] == 0 {
		return false
	}

	literals, distances: Huffman
	if !usable_code(build_huffman(&literals, lengths[:literal_count]), literals, literal_count) {
		return false
	}
	if !usable_code(build_huffman(&distances, lengths[literal_count:total]), distances, distance_count) {
		return false
	}
	return inflate_codes(inflater, &literals, &distances)
}

// An incomplete code is only allowed when it holds a single symbol.
@(private)
usable_code :: proc(left: int, huffman: Huffman, symbol_count: int) -> bool {
	if left < 0 {
		return false
	}
	return left == 0 || symbol_count - int(huffman.counts[0]) == 1
}

@(private)
read_code_lengths :: proc(reader: ^Bit_Reader, code: ^Huffman, lengths: []u8) -> bool {
	index := 0
	for index < len(lengths) {
		symbol, symbol_ok := decode_symbol(reader, code)
		if !symbol_ok {
			return false
		}
		if symbol < 16 {
			lengths[index] = u8(symbol)
			index += 1
			continue
		}
		repeated: u8 = 0
		repeat := 0
		extra_ok := false
		switch symbol {
		case 16:
			if index == 0 {
				return false
			}
			repeated = lengths[index - 1]
			repeat, extra_ok = read_bits(reader, 2)
			repeat += 3
		case 17:
			repeat, extra_ok = read_bits(reader, 3)
			repeat += 3
		case:
			repeat, extra_ok = read_bits(reader, 7)
			repeat += 11
		}
		if !extra_ok || index + repeat > len(lengths) {
			return false
		}
		for _ in 0 ..< repeat {
			lengths[index] = repeated
			index += 1
		}
	}
	return true
}
