# frozen_string_literal: true

require "zlib"

module Riggle
  # The few parts of ZIP archives that 3MF files use.
  module Zip
    module_function

    DIRECTORY = "PK\x01\x02".b.freeze
    ENDING = "PK\x05\x06".b.freeze
    # No model needs more for one file. A small archive could otherwise fill the memory.
    LARGEST = 1 << 30
    Entry = Struct.new(:method, :checksum, :packed, :size, :offset)
    private_constant :DIRECTORY, :ENDING, :LARGEST, :Entry

    # Returns the places of the files in an archive by their names.
    def entries(data)
      ending = data.rindex(ENDING) or raise ArgumentError, "the ZIP archive is truncated"
      count, _size, cursor = data.unpack("S<L<L<", offset: ending + 10)
      Array.new(count) do
        raise ArgumentError, "the ZIP archive is damaged" unless data.byteslice(cursor, 4) == DIRECTORY && data.bytesize >= cursor + 46

        method, _time, checksum, packed, size, name_size, extra_size, comment_size, _disk, _kind, _mode, offset = data.unpack("S<L<L<L<L<S<5L<2", offset: cursor + 10)
        name = data.byteslice(cursor + 46, name_size)
        size, packed, offset = large(data.byteslice(cursor + 46 + name_size, extra_size), size, packed, offset)
        cursor += 46 + name_size + extra_size + comment_size
        [name, Entry.new(method, checksum, packed, size, offset)]
      end.to_h
    end

    # Some programs store sizes with 64 bits even for small files.
    def large(extra, *values)
      return values unless values.include?(0xFFFFFFFF)

      cursor = 0
      while cursor + 4 <= extra.bytesize
        type, length = extra.unpack("S<2", offset: cursor)
        if type == 1
          longer = extra.byteslice(cursor + 4, length).unpack("Q<*")
          return values.map { |value| value == 0xFFFFFFFF ? longer.shift || value : value }
        end
        cursor += 4 + length
      end
      values
    end
    private_class_method :large

    def read(data, entry)
      raise ArgumentError, "a file in the ZIP archive is too large" if entry.size > LARGEST
      raise ArgumentError, "the ZIP archive is damaged" unless data.byteslice(entry.offset, 4) == "PK\x03\x04".b

      name_size, extra_size = data.unpack("S<2", offset: entry.offset + 26)
      packed = data.byteslice(entry.offset + 30 + name_size + extra_size, entry.packed)
      bytes = case entry.method
      when 0 then packed
      when 8 then inflate(packed, entry.size)
      else raise UnsupportedError, "unsupported ZIP compression: #{entry.method}"
      end
      raise ArgumentError, "the ZIP archive is damaged" unless bytes.bytesize == entry.size && Zlib.crc32(bytes) == entry.checksum

      bytes
    rescue Zlib::Error
      raise ArgumentError, "the ZIP archive is damaged"
    end

    def inflate(packed, size)
      stream = Zlib::Inflate.new(-Zlib::MAX_WBITS)
      bytes = "".b
      stream.inflate(packed) do |chunk|
        bytes << chunk
        break if bytes.bytesize > size
      end
      bytes
    ensure
      stream&.close
    end
    private_class_method :inflate

    # Writes the files, which are pairs of a name and bytes. The time is the earliest one of the format.
    def write(path, files)
      data = "".b
      directory = files.map do |name, bytes|
        stream = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
        packed = stream.deflate(bytes, Zlib::FINISH)
        stream.close
        fields = [20, 0, 8, 0, 0x21, Zlib.crc32(bytes), packed.bytesize, bytes.bytesize, name.bytesize, 0].pack("S<5L<3S<2")
        offset = data.bytesize
        data << "PK\x03\x04".b << fields << name << packed
        DIRECTORY + [20].pack("S<") + fields + [0, 0, 0, 0, offset].pack("S<3L<2") + name
      end.join
      File.binwrite(path, data + directory + ENDING + [0, 0, files.length, files.length, directory.bytesize, data.bytesize, 0].pack("S<4L<2S<"))
    end
  end
  private_constant :Zip
end
