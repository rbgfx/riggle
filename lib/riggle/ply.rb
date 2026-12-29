# frozen_string_literal: true

module Riggle
  # Triangles, or points when the file has no faces.
  module PLY
    module_function

    # Little endian and big endian codes of String#unpack, and the size in bytes.
    TYPES = {
      %w[char int8] => ["c", "c", 1], %w[uchar uint8] => ["C", "C", 1],
      %w[short int16] => ["s<", "s>", 2], %w[ushort uint16] => ["S<", "S>", 2],
      %w[int int32] => ["l<", "l>", 4], %w[uint uint32] => ["L<", "L>", 4],
      %w[float float32] => ["e", "g", 4], %w[double float64] => ["E", "G", 8]
    }.flat_map { |names, type| names.map { |name| [name, type.freeze] } }.to_h.freeze
    ORDERS = { "ascii" => nil, "binary_little_endian" => 0, "binary_big_endian" => 1 }.freeze
    UVS = [%w[s t], %w[u v], %w[texture_u texture_v]].each(&:freeze).freeze
    FACES = %w[vertex_indices vertex_index].freeze
    # The value of a color that is as bright as it can be.
    WHITE = { "uchar" => 255.0, "uint8" => 255.0, "ushort" => 65_535.0, "uint16" => 65_535.0 }.freeze
    Element = Struct.new(:name, :count, :properties)
    Property = Struct.new(:name, :type, :count_type)
    private_constant :TYPES, :ORDERS, :UVS, :FACES, :WHITE, :Element, :Property

    def load(path, normals: :keep)
      data = File.binread(path)
      order, elements, cursor, line_end = header(data)
      data, cursor = data.byteslice(cursor..).split(line_end), 0 unless order
      primitive = Primitive.new(indices: [])
      elements.each do |element|
        case element.name
        when "vertex"
          cursor = read_vertices(primitive, data, cursor, element, order)
        when "face"
          cursor = read_faces(primitive, data, cursor, element, order)
        else
          _, cursor = rows(data, cursor, element, [], order)
        end
      end
      finish(primitive, elements)
      Normals.shade([primitive], normals)
      Scene.new(meshes: [Mesh.new(name: File.basename(path), primitives: [primitive])], linear_colors: false)
    end

    # Writes the triangles and the points of the primitives as a binary file. A property that a vertex lacks is left out.
    def write(path, primitives)
      parts = primitives.reject { |primitive| primitive.mode == :lines }.map { |primitive| [primitive, primitive.indices || (0...primitive.positions.length).to_a] }
      parts = parts.reject { |_, indices| indices.empty? }
      raise ArgumentError, "there are no triangles or points to write" if parts.empty?

      normals, uvs = %i[normals uvs].map { |name| parts.all? { |primitive, _| primitive[name]&.none?(&:nil?) } }
      colors = parts.any? { |primitive, _| primitive.colors || primitive.material&.base_color_factor.to_a.any? { |value| value != 1 } }
      names = ["float x", "float y", "float z"]
      names += ["float nx", "float ny", "float nz"] if normals
      names += ["float s", "float t"] if uvs
      names += ["uchar red", "uchar green", "uchar blue", "uchar alpha"] if colors
      template = "e#{names.count { |name| name.start_with?("float") }}C*"
      vertices = []
      faces = []
      parts.each do |primitive, indices|
        used = indices.uniq.sort
        places = used.each_with_index.to_h { |index, place| [index, vertices.length + place] }
        base = primitive.material&.base_color_factor || [1, 1, 1, 1]
        used.each do |index|
          row = primitive.positions[index].to_a
          row += primitive.normals[index].to_a if normals
          row.push(primitive.uvs[index].x, 1.0 - primitive.uvs[index].y) if uvs
          row += (primitive.colors&.at(index)&.to_a || [1, 1, 1, 1]).zip(base).map { |value, factor| (value * factor * 255).round.clamp(0, 255) } if colors
          vertices << row.pack(template)
        end
        indices.each_slice(3) { |face| faces << [3, *places.values_at(*face)].pack("Cl<3") } if primitive.mode == :triangles
      end
      header = ["ply", "format binary_little_endian 1.0", "comment Written by Riggle", "element vertex #{vertices.length}", *names.map { |name| "property #{name}" }]
      header.push("element face #{faces.length}", "property list uchar int vertex_indices") if faces.any?
      File.binwrite(path, [*header, "end_header\n"].join("\n").b + vertices.join + faces.join)
      path
    end

    # Returns the byte order, the elements, where the data starts, and the line ending.
    def header(data)
      match = data.match(/\Aply[ \t]*(\r\n|\r|\n)(.*?\1)?end_header[ \t]*(?:\1|\r\n)/mn)
      raise ArgumentError, "not a PLY file" unless match

      order = :missing
      elements = []
      match[2].to_s.split(match[1]).each do |line|
        keyword, *fields = line.split
        case keyword
        when "format"
          order = ORDERS.fetch(fields.first) { |name| raise UnsupportedError, "unsupported PLY format: #{name}" }
        when "element"
          raise ArgumentError, "invalid PLY element: #{line}" unless fields.length == 2 && fields.last.match?(/\A\d+\z/)

          elements << Element.new(fields.first, fields.last.to_i, [])
        when "property"
          list = fields.shift(1) if fields.first == "list"
          *types, name = fields
          valid = elements.any? && types.length == (list ? 2 : 1) && types.all? { |type| TYPES.key?(type) }
          raise ArgumentError, "invalid PLY property: #{line}" if !valid || elements.last.properties.any? { |property| property.name == name }

          elements.last.properties << Property.new(name, types.last, list && types.first)
        end
      end
      raise ArgumentError, "PLY format is missing" if order == :missing

      [order, elements, match.end(0), match[1]]
    end
    private_class_method :header

    def read_vertices(primitive, data, cursor, element, order)
      properties = element.properties.reject(&:count_type).to_h { |property| [property.name.delete_prefix("diffuse_"), property] }
      raise ArgumentError, "PLY vertices need x, y, and z" unless properties.values_at("x", "y", "z").all?

      normal, uv, color = [[%w[nx ny nz]], UVS, [%w[red green blue]]].map { |choices| choices.find { |names| names.all? { |name| properties.key?(name) } } }
      color += ["alpha"] if color && properties.key?("alpha")
      wanted = [%w[x y z], normal, uv, color].compact.flatten.map { |name| properties[name] }
      whites = color&.map { |name| WHITE.fetch(properties[name].type, 1.0) }
      primitive.positions, primitive.normals, primitive.uvs, primitive.colors = [], *[normal, uv, color].map { |names| names && [] }
      values, cursor = rows(data, cursor, element, wanted, order)
      values.each do |row|
        x, y, z = row.shift(3)
        raise ArgumentError, "PLY vertices must be finite" unless x.finite? && y.finite? && z.finite?

        primitive.positions << Vec3.new(x: x, y: y, z: z)
        if normal
          x, y, z = row.shift(3)
          primitive.normals << Vec3.new(x: x, y: y, z: z)
        end
        if uv
          u, v = row.shift(2)
          primitive.uvs << Vec2.new(x: u, y: 1.0 - v)
        end
        next unless color

        red, green, blue, alpha = row
        primitive.colors << Color.new(r: red / whites[0], g: green / whites[1], b: blue / whites[2], a: alpha ? alpha / whites[3] : 1.0)
      end
      cursor
    end
    private_class_method :read_vertices

    def read_faces(primitive, data, cursor, element, order)
      corners = element.properties.find { |property| property.count_type && FACES.include?(property.name) }
      raise ArgumentError, "PLY faces need a list of vertex indices" unless corners

      faces, cursor = rows(data, cursor, element, [corners], order)
      faces.each do |(face)|
        raise ArgumentError, "PLY face needs at least three vertices" if face.length < 3

        (1...face.length - 1).each { |index| primitive.indices << face[0] << face[index] << face[index + 1] }
      end
      cursor
    end
    private_class_method :read_faces

    def finish(primitive, elements)
      raise ArgumentError, "PLY file has no vertices" unless primitive.positions

      if primitive.indices.any?
        raise ArgumentError, "PLY vertex index is out of range" unless primitive.indices.minmax.all? { |index| index.is_a?(Integer) && index.between?(0, primitive.positions.length - 1) }
      elsif elements.any? { |element| element.name == "tristrips" && element.count.positive? }
        raise UnsupportedError, "PLY triangle strips are not supported"
      else
        primitive.mode = :points
        primitive.indices = (0...primitive.positions.length).to_a
      end
    end
    private_class_method :finish

    # Returns the values of the wanted properties for each item of an element, and where the
    # next element starts.
    def rows(data, cursor, element, wanted, order)
      return text_rows(data, cursor, element, wanted) unless order
      return list_rows(data, cursor, element, wanted, order) if element.properties.any?(&:count_type)

      size = element.properties.sum { |property| TYPES[property.type].last }
      raise ArgumentError, "PLY file is truncated" if cursor + element.count * size > data.bytesize
      return [[], cursor + element.count * size] if wanted.empty?

      template = element.properties.map { |property| wanted.include?(property) ? TYPES[property.type][order] : "x#{TYPES[property.type].last}" }.join
      stored = element.properties & wanted
      places = wanted.map { |property| stored.index(property) } unless stored == wanted
      values = Array.new(element.count) do |index|
        row = data.unpack(template, offset: cursor + index * size)
        places ? row.values_at(*places) : row
      end
      [values, cursor + element.count * size]
    end
    private_class_method :rows

    def list_rows(data, cursor, element, wanted, order)
      steps = element.properties.map do |property|
        code, size = TYPES[property.type].values_at(order, 2)
        count_code, count_size = TYPES[property.count_type].values_at(order, 2) if property.count_type
        [code, size, count_code, count_size, wanted.index(property)]
      end
      values = []
      element.count.times do
        row = Array.new(wanted.length)
        steps.each do |code, size, count_code, count_size, place|
          count = 1
          if count_code
            raise ArgumentError, "PLY file is truncated" if cursor + count_size > data.bytesize

            count = data.unpack1(count_code, offset: cursor)
            raise ArgumentError, "invalid PLY list length: #{count}" unless count.is_a?(Integer) && count >= 0

            cursor += count_size
          end
          raise ArgumentError, "PLY file is truncated" if cursor + count * size > data.bytesize

          if place
            items = data.unpack("#{code}#{count}", offset: cursor)
            row[place] = count_code ? items : items.first
          end
          cursor += count * size
        end
        values << row
      end
      [values, cursor]
    end
    private_class_method :list_rows

    def text_rows(lines, cursor, element, wanted)
      raise ArgumentError, "PLY file is truncated" if cursor + element.count > lines.length

      convert = element.properties.map { |property| TYPES[property.type].first.match?(/[eE]/) ? ->(text) { Float(text) } : ->(text) { Integer(text, 10) } }
      values = Array.new(element.count) do |index|
        fields = lines[cursor + index].split
        position = 0
        row = Array.new(wanted.length)
        element.properties.each_with_index do |property, column|
          place = wanted.index(property)
          count = property.count_type ? Integer(fields[position].to_s, 10) : 1
          position += 1 if property.count_type
          items = fields[position, count]
          raise ArgumentError, "invalid PLY line: #{lines[cursor + index]}" unless items && items.length == count

          position += count
          next unless place

          items = items.map(&convert[column])
          row[place] = property.count_type ? items : items.first
        end
        row
      end
      [values, cursor + element.count]
    end
    private_class_method :text_rows
  end
end
