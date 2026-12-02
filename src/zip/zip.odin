package zip

// Reads a zip archive held in memory: the end of central directory
// record, the central directory, and entries that are stored or
// deflated. The central directory is authoritative for names and sizes.
// Every offset and size is checked against the archive length before
// anything is sliced or allocated, so a truncated or malformed archive
// gives an error. Zip64 and multi-disk archives are not supported.

import "core:hash"

Error :: enum {
	None,
	No_End_Of_Central_Directory,
	Multiple_Disks,
	Zip64_Not_Supported,
	Malformed_Central_Directory,
	Malformed_Local_Header,
	Encrypted_Entry,
	Unsupported_Method,
	Malformed_Data,
	Checksum_Mismatch,
}

METHOD_STORED :: 0
METHOD_DEFLATED :: 8

Entry :: struct {
	name:                string, // borrowed from the archive bytes
	method:              int,
	flags:               int,
	crc32:               u32,
	compressed_size:     int,
	uncompressed_size:   int,
	local_header_offset: int,
}

@(private)
END_OF_CENTRAL_DIRECTORY_SIGNATURE :: 0x06054b50

@(private)
CENTRAL_DIRECTORY_SIGNATURE :: 0x02014b50

@(private)
LOCAL_HEADER_SIGNATURE :: 0x04034b50

@(private)
END_OF_CENTRAL_DIRECTORY_SIZE :: 22

@(private)
CENTRAL_DIRECTORY_HEADER_SIZE :: 46

@(private)
LOCAL_HEADER_SIZE :: 30

@(private)
MAX_COMMENT_SIZE :: 0xffff

@(private)
FLAG_ENCRYPTED :: 0x1

describe :: proc(error: Error) -> string {
	switch error {
	case .None:
		return "no error"
	case .No_End_Of_Central_Directory:
		return "not a zip archive (no end of central directory record)"
	case .Multiple_Disks:
		return "multi-disk zip archives are not supported"
	case .Zip64_Not_Supported:
		return "zip64 archives are not supported"
	case .Malformed_Central_Directory:
		return "malformed zip central directory"
	case .Malformed_Local_Header:
		return "malformed zip local file header"
	case .Encrypted_Entry:
		return "encrypted zip entries are not supported"
	case .Unsupported_Method:
		return "unsupported zip compression method"
	case .Malformed_Data:
		return "malformed compressed data in zip entry"
	case .Checksum_Mismatch:
		return "zip entry checksum mismatch"
	}
	return "unknown zip error"
}

// The caller has checked that four bytes exist at `offset`.
@(private)
read_u32 :: proc(data: []byte, offset: int) -> u32 {
	return u32(data[offset]) | u32(data[offset + 1]) << 8 | u32(data[offset + 2]) << 16 | u32(data[offset + 3]) << 24
}

// The caller has checked that two bytes exist at `offset`.
@(private)
read_u16 :: proc(data: []byte, offset: int) -> int {
	return int(data[offset]) | int(data[offset + 1]) << 8
}

// Lists the entries of the central directory. Names borrow from `data`.
read_directory :: proc(data: []byte, allocator := context.allocator) -> (entries: []Entry, error: Error) {
	end_offset := find_end_of_central_directory(data)
	if end_offset < 0 {
		return nil, .No_End_Of_Central_Directory
	}
	if read_u16(data, end_offset + 4) != 0 || read_u16(data, end_offset + 6) != 0 {
		return nil, .Multiple_Disks
	}
	entry_count := read_u16(data, end_offset + 10)
	directory_size := read_u32(data, end_offset + 12)
	directory_offset := read_u32(data, end_offset + 16)
	if entry_count == 0xffff || directory_size == 0xffffffff || directory_offset == 0xffffffff {
		return nil, .Zip64_Not_Supported
	}
	directory_start := int(directory_offset)
	directory_end := directory_start + int(directory_size)
	if directory_end > end_offset || entry_count * CENTRAL_DIRECTORY_HEADER_SIZE > int(directory_size) {
		return nil, .Malformed_Central_Directory
	}
	entries = make([]Entry, entry_count, allocator)
	position := directory_start
	for index in 0 ..< entry_count {
		entry, next, entry_error := read_directory_entry(data, position, directory_end)
		if entry_error != .None {
			delete(entries, allocator)
			return nil, entry_error
		}
		entries[index] = entry
		position = next
	}
	return entries, .None
}

// Scans backwards, since the record ends the archive and only a comment
// of at most 64 KiB may follow it. Returns -1 when there is none.
@(private)
find_end_of_central_directory :: proc(data: []byte) -> int {
	if len(data) < END_OF_CENTRAL_DIRECTORY_SIZE {
		return -1
	}
	lowest := max(0, len(data) - END_OF_CENTRAL_DIRECTORY_SIZE - MAX_COMMENT_SIZE)
	for offset := len(data) - END_OF_CENTRAL_DIRECTORY_SIZE; offset >= lowest; offset -= 1 {
		if read_u32(data, offset) != END_OF_CENTRAL_DIRECTORY_SIGNATURE {
			continue
		}
		comment_length := read_u16(data, offset + 20)
		if offset + END_OF_CENTRAL_DIRECTORY_SIZE + comment_length <= len(data) {
			return offset
		}
	}
	return -1
}

@(private)
read_directory_entry :: proc(data: []byte, position: int, directory_end: int) -> (entry: Entry, next: int, error: Error) {
	if directory_end - position < CENTRAL_DIRECTORY_HEADER_SIZE || read_u32(data, position) != CENTRAL_DIRECTORY_SIGNATURE {
		return {}, 0, .Malformed_Central_Directory
	}
	name_length := read_u16(data, position + 28)
	extra_length := read_u16(data, position + 30)
	comment_length := read_u16(data, position + 32)
	next = position + CENTRAL_DIRECTORY_HEADER_SIZE + name_length + extra_length + comment_length
	if next > directory_end {
		return {}, 0, .Malformed_Central_Directory
	}
	compressed_size := read_u32(data, position + 20)
	uncompressed_size := read_u32(data, position + 24)
	local_header_offset := read_u32(data, position + 42)
	if compressed_size == 0xffffffff || uncompressed_size == 0xffffffff || local_header_offset == 0xffffffff {
		return {}, 0, .Zip64_Not_Supported
	}
	name_start := position + CENTRAL_DIRECTORY_HEADER_SIZE
	entry = Entry {
		name                = string(data[name_start:][:name_length]),
		flags               = read_u16(data, position + 8),
		method              = read_u16(data, position + 10),
		crc32               = read_u32(data, position + 16),
		compressed_size     = int(compressed_size),
		uncompressed_size   = int(uncompressed_size),
		local_header_offset = int(local_header_offset),
	}
	return entry, next, .None
}

find :: proc(entries: []Entry, name: string) -> (entry: Entry, found: bool) {
	for candidate in entries {
		if candidate.name == name {
			return candidate, true
		}
	}
	return {}, false
}

// Returns the uncompressed bytes of an entry, checked against its size
// and CRC-32 from the central directory.
extract :: proc(data: []byte, entry: Entry, allocator := context.allocator) -> (content: []byte, error: Error) {
	if entry.flags & FLAG_ENCRYPTED != 0 {
		return nil, .Encrypted_Entry
	}
	compressed, compressed_error := entry_data(data, entry)
	if compressed_error != .None {
		return nil, compressed_error
	}
	switch entry.method {
	case METHOD_STORED:
		if entry.compressed_size != entry.uncompressed_size {
			return nil, .Malformed_Data
		}
		content = make([]byte, len(compressed), allocator)
		copy(content, compressed)
	case METHOD_DEFLATED:
		inflated, ok := inflate(compressed, entry.uncompressed_size, allocator)
		if !ok {
			return nil, .Malformed_Data
		}
		content = inflated
	case:
		return nil, .Unsupported_Method
	}
	if hash.crc32(content) != entry.crc32 {
		delete(content, allocator)
		return nil, .Checksum_Mismatch
	}
	return content, .None
}

// The local header repeats the name and may carry a different extra
// field, so only its lengths are taken from it to find the data.
@(private)
entry_data :: proc(data: []byte, entry: Entry) -> (compressed: []byte, error: Error) {
	offset := entry.local_header_offset
	if offset > len(data) - LOCAL_HEADER_SIZE || read_u32(data, offset) != LOCAL_HEADER_SIGNATURE {
		return nil, .Malformed_Local_Header
	}
	start := offset + LOCAL_HEADER_SIZE + read_u16(data, offset + 26) + read_u16(data, offset + 28)
	if start > len(data) || entry.compressed_size > len(data) - start {
		return nil, .Malformed_Local_Header
	}
	return data[start:][:entry.compressed_size], .None
}
