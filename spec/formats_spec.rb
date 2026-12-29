# frozen_string_literal: true

RSpec.describe "Model files" do
  around { |example| Dir.mktmpdir { |directory| Dir.chdir(directory) { example.run } } }

  def vec(x, y, z) = Riggle::Vec3.new(x: x, y: y, z: z)

  def load(name, data, **options)
    File.binwrite(name, data)
    Riggle.load(name, **options)
  end

  def shapes(...) = load(...).meshes.first.primitives

  let(:triangle) { "v 0 0 0\nv 1 0 0\nv 0 1 0\n" }

  describe "OBJ" do
    it "reads names, and falls back to a white material" do
      scene = load("a b.obj", "# comment\no thing\ng group\ns off\n#{triangle}f 1 2 3\n\nusemtl  two   words\nf 3 2 1\nusemtl default\nf 1 3 2\n")
      expect([scene.meshes.length, scene.meshes.first.name, scene.materials, scene.nodes]).to eq([1, "a b.obj", [], []])
      parts = scene.meshes.first.primitives
      expect(parts.map { |part| [part.material.name, part.material.base_color_factor, part.mode, part.indices] }).to eq([["default", [1, 1, 1, 1], :triangles, [0, 1, 2, 0, 2, 1]], ["two words", [1, 1, 1, 1], :triangles, [0, 1, 2]]])
      expect(parts.last.positions.map(&:to_a)).to eq([[0, 1, 0], [1, 0, 0], [0, 0, 0]])
      expect(load("empty.obj", "# nothing\n").meshes.first.primitives).to eq([])
    end

    it "cuts faces into triangles unless told otherwise" do
      text = "v 0 0 0\nv 2 0 0\nv 3 1 0\nv 1 2 0\nv 0 1 0\nf 1 2 3 4 5\nf 5 4 1\n"
      expect(shapes("a.obj", text).first.indices).to eq([0, 1, 2, 0, 2, 3, 0, 3, 4, 4, 3, 0])
      expect(shapes("a.obj", text, triangulate: false).first.indices).to eq([0, 1, 2, 3, 4, 4, 3, 0])
      expect(shapes("a.obj", text, triangulate: false, normals: :force_smooth).first.normals.map(&:to_a)).to eq([[0, 0, 1]] * 5)
    end

    it "adds up all triangles of a face with many corners" do
      points = [[0, 0, 0], [2, 0, 1], [3, 1, -1], [1, 2, 2], [0, 1, 0.5], [-1, 0.5, -2]]
      # The normal of a bent face, by the formula of Newell.
      sums = [1, 2, 0].map { |axis| other = (axis + 1) % 3; points.zip(points.rotate).sum { |one, two| (one[axis] - two[axis]) * (one[other] + two[other]) } }
      length = Math.sqrt(sums.sum { |value| value * value })
      wanted = sums.map { |value| be_within(1e-9).of(value / length) }
      text = "#{points.map { |point| "v #{point.join(" ")}\n" }.join}f 1 2 3 4 5 6\n"
      %i[flat smooth].each { |option| expect(shapes("a.obj", text, triangulate: false, normals: option).first.normals.map(&:to_a)).to all(match(wanted)) }
    end

    it "reads colors behind the points" do
      colors = ->(line) { shapes("a.obj", "#{line}\nv 1 0 0\nv 0 1 0\nf 1 2 3\n").first.colors }
      expect(colors.call("v 0 0 0 0.25 0.5 0.75").map { |color| color&.to_a }).to eq([[0.25, 0.5, 0.75, 1], nil, nil])
      expect(["v 0 0 0 1", "v 0 0 0 1 1"].map(&colors)).to eq([nil, nil])
    end

    it "reads each part of a corner by itself" do
      text = "#{triangle}vt 0.25 0.5\nvt 1 0 9\nvn 0 0 1\nvn 1 0 0\n"
      full = shapes("a.obj", "#{text}f 1/1/1 2/2/2 -1/-1/-1\nf 3/-2/-2 1/1/1 3\n").first
      expect(full.indices).to eq([0, 1, 2, 3, 0, 4])
      expect(full.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], *[[0, 1, 0]] * 3])
      expect(full.uvs.map { |uv| uv&.to_a }).to eq([[0.25, 0.5], [1, 1], [1, 1], [0.25, 0.5], nil])
      expect(full.normals.map { |normal| normal&.to_a }).to eq([[0, 0, 1], [1, 0, 0], [1, 0, 0], [0, 0, 1], nil])
      expect(full.colors).to be_nil

      { "f 1 2" => "OBJ face needs at least three vertices", "f 1 2 4" => "OBJ index out of range: 4", "f 1 2 0" => "OBJ index out of range: 0", "f 1 2 -4" => "OBJ index out of range: -4",
        "f 1 2/3 3" => "OBJ index out of range: 2/3", "f 1 2//3 3" => "OBJ index out of range: 2//3", "f 1 2//-3 3" => "OBJ index out of range: 2//-3", "f 1 2 x" => "invalid OBJ vertex: x", "f 1 2 3.5" => "invalid OBJ vertex: 3.5",
        "f 1 2 3/1/1/1" => "invalid OBJ vertex: 3/1/1/1", "f 1 2 /1" => "OBJ position index is missing", "p 1a" => "invalid OBJ vertex: 1a" }.each do |line, message|
        expect { shapes("a.obj", "#{text}#{line}\n") }.to raise_error(ArgumentError, message)
      end
      expect { shapes("a.obj", "f 1 2 3\n") }.to raise_error(ArgumentError, "OBJ index out of range: 1")
      ["1e999 0 0", "0 1e999 0", "0 0 -1e999"].each { |point| expect { shapes("a.obj", "v #{point}\n") }.to raise_error(ArgumentError, "OBJ vertices must be finite") }
    end

    it "continues lines that end with a backslash" do
      expect(shapes("a.obj", "v 0 0 \\\n0\nv 1 0 0\nv 0 \\\r\n1 0\nf 1 2 \\\n3\n").first.positions.map(&:to_a)).to eq([[0, 0, 0], [1, 0, 0], [0, 1, 0]])
    end

    it "adds normals only where they are missing" do
      text = "#{triangle}v 0 0 1\nvn 1 0 0\nf 1//1 2//1 3//1\nusemtl b\nf 1 4 2\nl 1 2\n"
      normals = ->(option) { shapes("a.obj", text, normals: option).map { |shape| shape.normals&.map { |normal| normal.to_a.map { |value| value.round(3) } } } }
      slope = [0, 0.707, 0.707]
      expect(normals.call(:keep)).to eq([[[1, 0, 0]] * 3, nil, nil])
      expect(normals.call(:smooth)).to eq([[[1, 0, 0]] * 3, [slope, [0, 1, 0], slope], nil])
      expect(normals.call(:force_smooth)).to eq([[slope, slope, [0, 0, 1]], [slope, [0, 1, 0], slope], nil])
      expect(normals.call(:flat)).to eq([[[0, 0, 1]] * 3, [[0, 1, 0]] * 3, nil])
    end

    it "finds the files of its materials" do
      Dir.mkdir("looks")
      File.write("looks/my paint.mtl", "newmtl a\nPm 0.25\nPr 0.5\nmap_Ke -bm 1 glow.png\nnorm -o 1 0 0 -texres 512 rough map.png\nmap_Kd -blendu off -imfchan r red.png\n\n# d 0\nnewmtl b c\nKd 1 0.5\n")
      text = "mtllib my paint.mtl\nmtllib lost.mtl\n#{triangle}usemtl a\nf 1 2 3\nusemtl b c\nf 1 2 3\n"
      scene = load("a.obj", text, base_dir: "looks")
      first, second = scene.meshes.first.primitives.map(&:material)
      expect(scene.materials).to match([equal(first), equal(second)])
      expect(first.to_h.compact.except(:base_color_texture, :emissive_texture, :normal_texture)).to eq(name: "a", base_color_factor: [1, 1, 1, 1], metallic: 0.25, roughness: 0.5)
      expect(first.to_h.values_at(:base_color_texture, :emissive_texture, :normal_texture).map(&:path)).to eq(["r red.png", "glow.png", "rough map.png"].map { |name| File.expand_path("looks/#{name}") })
      expect([second.name, second.base_color_factor]).to eq(["b c", [1, 1, 1, 1]])
      expect(load("a.obj", text).materials).to eq([])

      # A name with a space is one file when there is one, and else the names of two.
      { "one.mtl" => "one", "two.mtl" => "two", "one two.mtl" => "both" }.each { |name, material| File.write(name, "newmtl #{material}\n") }
      expect(load("a.obj", "mtllib one two.mtl\n").materials.map(&:name)).to eq(["both"])
      expect(load("a.obj", "mtllib two.mtl one.mtl\n").materials.map(&:name)).to eq(%w[two one])
    end

    it "reads the numbers and the textures of its materials" do
      { "Tr 0.25" => [1, 1, 1, 0.75], "d 0.25\nKd 0.5 0.6 0.7" => [0.5, 0.6, 0.7, 0.25], "Kd 0.5 0.6 0.7 0.8" => [0.5, 0.6, 0.7, 1], "#d 0.5\n\n# Kd 0 0 0" => [1, 1, 1, 1] }.each do |lines, color|
        File.write("a.mtl", "newmtl a\n#{lines}\n")
        expect(load("a.obj", "mtllib a.mtl\n").materials.first.base_color_factor).to eq(color), lines
      end
      { "-wood" => "-wood", "-clamp wood.png" => "wood.png", "-clamp on wood.png" => "wood.png", "-s 1" => "1", "-s 1 1 1 wood.png" => "wood.png", "-s 1 -clamp off 2" => "2" }.each do |line, name|
        File.write("a.mtl", "newmtl a\nmap_Kd #{line}\n")
        expect(load("a.obj", "mtllib a.mtl\n").materials.first.base_color_texture.path).to eq(File.expand_path(name)), line
      end
    end
  end

  describe "PLY" do
    let(:points) { [[0, 0, 0], [1, 0, 0], [0, 1, 0]] }

    def ply(format, *lines) = "ply\nformat #{format} 1.0\n#{lines.map { |line| "#{line}\n" }.join}end_header\n"

    it "reads every type of number in both orders of bytes" do
      codes = { "char" => "c", "int8" => "c", "uchar" => "C", "uint8" => "C", "short" => "s", "int16" => "s", "ushort" => "S", "uint16" => "S",
                "int" => "l", "int32" => "l", "uint" => "L", "uint32" => "L", "float" => %w[e g], "float32" => %w[e g], "double" => %w[E G], "float64" => %w[E G] }
      codes.each do |type, code|
        highest = { "c" => 100, "C" => 200, "s" => 30_000, "S" => 60_000, "l" => 2_000_000_000, "L" => 4_000_000_000 }.fetch(code, 0.5)
        vertices = [[highest, 1, 2], [3, 4, 5], [6, 7, 8]]
        lowest = %w[c s l].include?(code) || code.is_a?(Array) ? -7 : 7
        vertices[1][0] = lowest
        faces = [3, 2, 0, 1]
        ["<", ">"].each_with_index do |order, index|
          pack = code.is_a?(Array) ? code[index] : code + (%w[c C].include?(code) ? "" : order)
          lines = ["element vertex 3", *%w[x y z].map { |name| "property #{type} #{name}" }, "element face 1", "property list #{code.is_a?(Array) ? "uchar" : type} int vertex_indices"]
          count = code.is_a?(Array) ? "C" : pack
          data = ply(index.zero? ? "binary_little_endian" : "binary_big_endian", *lines) + vertices.flatten.pack("#{pack}*") + faces.pack("#{count}l#{order}3")
          shape = shapes("a.ply", data).first
          expect([shape.positions.map(&:to_a), shape.indices]).to eq([vertices, [2, 0, 1]])
        end
        text = "#{ply("ascii", "element vertex 1", *%w[x y z].map { |name| "property #{type} #{name}" })}#{highest} #{lowest} 3\n"
        expect(shapes("a.ply", text).first.positions.first.to_a).to eq([highest, lowest, 3])
      end
    end

    it "reads the names that other programs use" do
      [%w[s t], %w[u v], %w[texture_u texture_v]].each do |names|
        text = "#{ply("ascii", "obj_info made by hand", "element vertex 1", "property float x", *names.map { |name| "property float #{name}" }, "property float y", "property float z")}1 0.25 0.75 2 3\n"
        shape = shapes("a.ply", text).first
        expect([shape.positions.first.to_a, shape.uvs.first.to_a, shape.normals, shape.colors]).to eq([[1, 2, 3], [0.25, 0.25], nil, nil])
      end
      { "uchar" => 255, "uint8" => 255, "ushort" => 65_535, "uint16" => 65_535, "float" => 1.0, "double" => 1.0 }.each do |type, white|
        lines = ["element vertex 1", *%w[x y z].map { |name| "property float #{name}" }, *%w[red green blue alpha].map { |name| "property #{type} diffuse_#{name}" }]
        half = white == 1.0 ? 0.2 : white / 5
        expect(shapes("a.ply", "#{ply("ascii", *lines)}0 0 0 #{white} #{half} 0 #{half}\n").first.colors.first.to_a).to eq([1, 0.2, 0, 0.2])
        expect(shapes("a.ply", "#{ply("ascii", *lines[0..-2])}0 0 0 #{half} 0 #{white}\n").first.colors.first.to_a).to eq([0.2, 0, 1, 1])
      end
      mixed = %w[uchar ushort float ushort].zip(%w[red green blue alpha]).map { |type, name| "property #{type} #{name}" }
      expect(shapes("a.ply", "#{ply("ascii", "element vertex 1", *%w[x y z].map { |name| "property float #{name}" }, *mixed)}0 0 0 51 13107 0.2 13107\n").first.colors.first.to_a).to eq([0.2] * 4)
      # A color without a blue, or a normal without a z, is none.
      text = "#{ply("ascii", "element vertex 1", *%w[x y z nx ny red green s].map { |name| "property float #{name}" })}1 2 3 4 5 6 7 8\n"
      expect(shapes("a.ply", text).first.to_h.compact.keys).to eq(%i[positions indices mode])
    end

    it "skips lists and elements that it does not know, in any order" do
      lines = ["element camera 2", "property float fov", "element face 1", "property uchar flag", "property list uchar ushort vertex_index", "property list uchar float texcoord", "element edge 2", "property list uchar double ends",
               "element vertex 3", "property list uchar short links", "property float x", "property float y", "property double z"]
      rows = { "" => [[1.5], [2.5], [9, 3, 2, 1, 0, 2, 0.5, 0.25], [2, 1.5, 2.5], [0]], "vertex" => points.map { |point| [2, 7, -7, *point] } }
      text = ply("ascii", *lines) + rows.values.flatten(1).map { |row| "#{row.join(" ")}\n" }.join
      binary = [["binary_little_endian", "eeCCS<3Ce2CE2C", "Cs<2e2E"], ["binary_big_endian", "ggCCS>3Cg2CG2C", "Cs>2g2G"]].map do |format, first, vertex|
        ply(format, *lines) + rows[""].flatten.pack(first) + rows["vertex"].map { |row| row.pack(vertex) }.join
      end
      [text, *binary].each do |data|
        shape = shapes("a.ply", data).first
        expect([shape.positions.map(&:to_a), shape.indices, shape.mode]).to eq([points, [2, 1, 0], :triangles])
      end
      binary.each { |data| expect { shapes("a.ply", data[0..-2]) }.to raise_error(ArgumentError, "PLY file is truncated") }
    end

    it "accepts the line endings of all systems" do
      text = "#{ply("ascii", "element vertex 1", "property float x", "property float y", "property float z")}1 2 3\n"
      ["\n", "\r\n", "\r"].each { |ending| expect(shapes("a.ply", text.gsub("\n", ending)).first.positions.map(&:to_a)).to eq([[1, 2, 3]]) }
      expect(shapes("a.ply", text.sub("ply\n", "ply \t\n").sub("end_header\n", "end_header  \n")).first.positions.length).to eq(1)
      expect(shapes("a.ply", text, normals: :flat).first.normals).to be_nil
    end

    it "says what is wrong with a file" do
      vertex = ["element vertex 3", "property float x", "property float y", "property float z"]
      face = ["element face 1", "property list uchar int vertex_indices"]
      rows = "0 0 0\n1 0 0\n0 1 0\n"
      {
        "ply\nend_header\n" => "PLY format is missing", "ply\nelement vertex 1\nend_header\n" => "PLY format is missing", "ply\nformat ascii 1.0\n" => "not a PLY file", "xply\nend_header\n" => "not a PLY file",
        ply("ascii") => "PLY file has no vertices", ply("ascii", "element vertex") => "invalid PLY element: element vertex", ply("ascii", "element vertex 3 4") => "invalid PLY element: element vertex 3 4",
        ply("ascii", "element vertex 3x") => "invalid PLY element: element vertex 3x", ply("ascii", "property float x") => "invalid PLY property: property float x", ply("ascii", *vertex, "property float x") => "invalid PLY property: property float x",
        ply("ascii", *vertex, "property float") => "invalid PLY property: property float", ply("ascii", *vertex, "property float int w") => "invalid PLY property: property float int w",
        ply("ascii", *vertex, "property list int w") => "invalid PLY property: property list int w", ply("ascii", *vertex, "property list half int w") => "invalid PLY property: property list half int w",
        ply("ascii", *vertex.first(3)) => "PLY vertices need x, y, and z", ply("ascii", "element vertex 3", *%w[x y z].map { |name| "property list uchar float #{name}" }) => "PLY vertices need x, y, and z",
        ply("ascii", *vertex, "element face 1", "property int vertex_indices") + rows + "3\n" => "PLY faces need a list of vertex indices", ply("ascii", *vertex, *face) + rows + "3 0 1 3\n" => "PLY vertex index is out of range",
        ply("ascii", *vertex, *face).sub("uchar int", "uchar float") + rows + "3 0 1 1.5\n" => "PLY vertex index is out of range", ply("ascii", *vertex, *face) + rows + "2 0 1\n" => "PLY face needs at least three vertices",
        ply("ascii", *vertex, *face) + rows => "PLY file is truncated", ply("ascii", *vertex, *face) + rows + "4 0 1 2\n" => "invalid PLY line: 4 0 1 2", ply("ascii", *vertex) + rows.sub("1 0 0", "1 0") => "invalid PLY line: 1 0",
        ply("ascii", *vertex) + rows.sub("1 0 0", "1 nan 0") => /nan/, ply("ascii", *vertex, *face) + rows + "3 0 1 0x2\n" => /0x2/, ply("ascii", *vertex, *face) + rows + "x 0 1 2\n" => /x/
      }.each { |data, message| expect { shapes("a.ply", data) }.to raise_error(ArgumentError, message) }
      [0, 1, 2].each do |axis|
        point = [0, 0, 0].tap { |values| values[axis] = Float::INFINITY }
        expect { shapes("a.ply", ply("binary_little_endian", "element vertex 1", *vertex.drop(1)) + point.pack("e3")) }.to raise_error(ArgumentError, "PLY vertices must be finite")
      end
      little = ply("binary_little_endian", *vertex, *face).sub("list uchar", "list char") + points.flatten.pack("e*")
      expect { shapes("a.ply", little + [-1].pack("c")) }.to raise_error(ArgumentError, "invalid PLY list length: -1")
      ["", [3].pack("c"), [3, 0, 1].pack("cl<2")].each { |rest| expect { shapes("a.ply", little + rest) }.to raise_error(ArgumentError, "PLY file is truncated") }
      solid = ply("binary_little_endian", *vertex) + points.flatten.pack("e*")
      expect { shapes("a.ply", solid[0..-2]) }.to raise_error(ArgumentError, "PLY file is truncated")
      expect { shapes("a.ply", little.sub("list char", "list float") + [1.5].pack("e")) }.to raise_error(ArgumentError, "invalid PLY list length: 1.5")
      # Strips of triangles matter only when there are some.
      strips = ->(count) { ply("ascii", *vertex, "element tristrips #{count}", "property list int int vertex_indices") + rows + "3 0 1 2\n" * count }
      expect { shapes("a.ply", strips.call(1)) }.to raise_error(Riggle::UnsupportedError, "PLY triangle strips are not supported")
      expect(shapes("a.ply", strips.call(0)).first.mode).to eq(:points)
    end

    it "reads a face with ten corners" do
      ring = (0..9).map { |index| "#{index} #{index * index} 0\n" }.join
      text = "#{ply("ascii", "element vertex 10", "property float x", "property float y", "property float z", "element face 1", "property list uchar int vertex_indices")}#{ring}010 #{(0..9).to_a.join(" ")}\n"
      expect(shapes("a.ply", text).first.indices).to eq((1..8).flat_map { |index| [0, index, index + 1] })
    end

    it "multiplies the colors of vertices and materials within the range of a byte" do
      color = ->(*values) { Riggle::Color.new(**%i[r g b a].zip(values).to_h) }
      corners = points.map { |point| vec(*point) }
      up = [vec(0, 0, 1)] * 3
      painted = Riggle::Primitive.new(positions: corners, normals: up, indices: [0, 1, 2, 2, 1, 0], colors: [nil, color.call(-1, 1, 9, 0), color.call(1, 1, 0.5, 1)], material: Riggle::Material.new(base_color_factor: [0.2, 0.4, 0.6, 0.8]))
      plain = Riggle::Primitive.new(positions: corners, normals: up, colors: [color.call(0.2, 0.4, 0.6, 0.8)] * 3)
      empty = Riggle::Primitive.new(positions: [], indices: [])
      Riggle::PLY.write("b.ply", [painted, empty, plain])
      data = File.binread("b.ply").split("end_header\n".b, 2).last
      expect(data.unpack("x24C4" * 6).each_slice(4).to_a).to eq([[51, 102, 153, 204], [0, 102, 255, 0], [51, 102, 77, 204], *[[51, 102, 153, 204]] * 3])
      expect(data.unpack("Cl<3" * 3, offset: 28 * 6)).to eq([3, 0, 1, 2, 3, 2, 1, 0, 3, 3, 4, 5])
      expect { Riggle::PLY.write("b.ply", [empty]) }.to raise_error(ArgumentError, "there are no triangles or points to write")
    end

    it "writes the bytes that the format describes" do
      paint = Riggle::Material.new(base_color_factor: [0.5, 1, 2, 1])
      shape = Riggle::Primitive.new(positions: points.map { |point| vec(*point) }, indices: [2, 1, 0], material: paint)
      Riggle::PLY.write("b.ply", [shape])
      header = "ply\nformat binary_little_endian 1.0\ncomment Written by Riggle\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\n" \
               "property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar alpha\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n"
      expect(File.binread("b.ply")).to eq(header.b + points.map { |point| [*point, 128, 255, 255, 255].pack("e3C4") }.join + [3, 2, 1, 0].pack("Cl<3"))
      # A white material is no color, and a missing color counts as white.
      Riggle::PLY.write("b.ply", [shape.dup.tap { |copy| copy.material = Riggle::Material.new(base_color_factor: [1, 1, 1, 1]) }, shape.dup.tap { |copy| copy.material = nil }])
      expect(File.binread("b.ply")).to include("property float z\nelement face 2").and include("element vertex 6\n")
      spotted = shape.dup.tap { |copy| copy.material, copy.colors = nil, [nil, Riggle::Color.new(r: 0.2, g: 0, b: 0, a: 1), nil] }
      Riggle::PLY.write("b.ply", [spotted])
      expect(shapes("c.ply", File.binread("b.ply")).first.colors.map { |color| (color.r * 255).round }).to eq([255, 51, 255])
      gaps = shape.dup.tap { |copy| copy.normals, copy.uvs = [vec(0, 0, 1), nil, vec(0, 0, 1)], [Riggle::Vec2.new(x: 0, y: 0)] * 3 }
      Riggle::PLY.write("b.ply", [gaps])
      expect(File.binread("b.ply")).to include("property float z\nproperty float s\nproperty float t\nproperty uchar red")
    end
  end

  describe "STL" do
    let(:facet) { ->(*corners) { [0, 0, 0, *corners.flatten, 0].pack("e12S<") } }

    it "writes the bytes that the format describes" do
      corners = [vec(1, 0, 0), vec(1, 2, 0), vec(1, 0, 3)]
      loose = Riggle::Primitive.new(positions: corners)
      empty = Riggle::Primitive.new(positions: corners, indices: [2, 0, 0])
      Riggle::STL.write("b.stl", [loose, empty])
      expect(File.binread("b.stl")).to eq("Written by Riggle".ljust(80, "\0").b + [2].pack("L<") + [1, 0, 0, 1, 0, 0, 1, 2, 0, 1, 0, 3, 0].pack("e12S<") + [0, 0, 0, 1, 0, 3, 1, 0, 0, 1, 0, 0, 0].pack("e12S<"))
    end

    it "tells text and binary files apart" do
      text = "\xEF\xBB\xBF \n solid x\nfacet normal 0 0 1\nouter loop\n\tvertex 1e0 0 0\nvertex +1 2E0 .5\n vertex 1 0 3\nendloop\nendfacet\nendsolid\n".b
      expect(shapes("a.stl", text).first.positions.map(&:to_a)).to eq([[1, 0, 0], [1, 2, 0.5], [1, 0, 3]])
      expect(shapes("a.stl", "solid\nendsolid").first.positions).to eq([])
      header = "solid facet\nfacet".ljust(80).b
      expect(shapes("a.stl", header + [1].pack("L<") + facet.call([0, 0, 0], [1, 0, 0], [0, 1, 0])).first.indices).to eq([0, 1, 2])
      expect(shapes("a.stl", header + [0].pack("L<")).first.positions).to eq([])
      # Bytes after the last triangle do not matter.
      longer = "solid part".ljust(80).b + [2].pack("L<") + facet.call([0, 0, 0], [1, 0, 0], [0, 1, 0]) + facet.call([0, 0, 1], [1, 0, 0], [0, 1, 0]) + "more"
      shape = shapes("a.stl", longer).first
      expect([shape.positions.map(&:to_a), shape.indices]).to eq([[[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]], [0, 1, 2, 3, 1, 2]])
      expect { shapes("a.stl", "part".ljust(83)) }.to raise_error(ArgumentError, "not an STL file")
      [0, 1, 2].each do |axis|
        corner = [0, 0, 0].tap { |values| values[axis] = Float::NAN }
        expect { shapes("a.stl", "\0" * 80 + [1].pack("L<") + facet.call([0, 0, 0], corner, [0, 1, 0])) }.to raise_error(ArgumentError, "STL vertices must be finite")
      end
      expect { shapes("a.stl", text.sub("+1 2E0 .5", "1 2 3 4")) }.to raise_error(ArgumentError, "invalid STL vertex: 1 2 3 4")
      expect(load("part.stl", text).meshes.first.name).to eq("part.stl")
    end
  end

  describe "GLB" do
    # Reads the two chunks of a file without the loader.
    def chunks(path)
      bytes = File.binread(path)
      magic, version, length, size, type = bytes.unpack("a4L<3a4")
      rest, name = bytes.unpack("L<a4", offset: 20 + size)
      expect([magic, version, length, type, name, rest, size % 4, length % 4]).to eq(["glTF", 2, bytes.bytesize, "JSON", "BIN\0", bytes.bytesize - 28 - size, 0, 0])
      [JSON.parse(bytes[20, size], symbolize_names: true), bytes[28 + size..]]
    end

    it "writes the structure that the format describes" do
      points = [vec(9, 9, 9), vec(-1, 0, 0.1), vec(2, 0, 0), vec(0, 3, 0)]
      look = Riggle::Material.new(name: "ä", base_color_factor: [1, 0.5, 2, 0.5])
      shape = Riggle::Primitive.new(positions: points, normals: [vec(0, 0, 1), vec(0, 0, 0), vec(0, 3, 4), vec(1, 0, 0)], indices: [3, 1, 2], material: look,
                                    uvs: [nil, nil, Riggle::Vec2.new(x: 1, y: 0.5), Riggle::Vec2.new(x: 0, y: 1)], colors: [nil, nil, *[Riggle::Color.new(r: 0, g: 0.5, b: 1, a: 1)] * 2])
      dots = Riggle::Primitive.new(positions: points.last(2), mode: :points)
      expect(Riggle::GLB.write("a.glb", [shape, dots, shape.dup, Riggle::Primitive.new(positions: [])])).to eq("a.glb")
      json, data = chunks("a.glb")
      expect(json.slice(:asset, :scene, :scenes, :nodes, :buffers)).to eq(asset: { version: "2.0", generator: "Riggle #{Riggle::VERSION}" }, scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }], buffers: [{ byteLength: data.bytesize }])
      expect(json.keys).not_to include(:images, :textures, :extensionsUsed)
      shapes = json[:meshes].first[:primitives]
      expect(json[:meshes].length).to eq(1)
      expect(shapes.map { |part| part.slice(:mode, :material) }).to eq([{ mode: 4, material: 0 }, { mode: 0, material: 1 }, { mode: 4, material: 0 }])
      expect(shapes[0]).to include(attributes: { POSITION: 0, NORMAL: 1, TEXCOORD_0: 2, COLOR_0: 3 }, indices: 4)
      expect(shapes[1]).to eq(mode: 0, material: 1, attributes: { POSITION: 5 })

      read = lambda do |index|
        accessor = json[:accessors][index]
        view = json[:bufferViews][accessor[:bufferView]]
        expect([view[:buffer], view[:byteOffset] % 4]).to eq([0, 0])
        data.unpack({ 5126 => "e", 5123 => "S<" }[accessor[:componentType]] + (view[:byteLength] / { 5126 => 4, 5123 => 2 }[accessor[:componentType]]).to_s, offset: view[:byteOffset])
      end
      single = [0.1].pack("e").unpack1("e")
      expect(json[:accessors].first(5).map { |accessor| accessor.slice(:type, :count, :componentType) }).to eq(
        [["VEC3", 3, 5126], ["VEC3", 3, 5126], ["VEC2", 3, 5126], ["VEC4", 3, 5126], ["SCALAR", 3, 5123]].map { |type, count, component| { type: type, count: count, componentType: component } }
      )
      expect(json[:accessors][0].slice(:min, :max)).to eq(min: [-1, 0, 0], max: [2, 3, single])
      expect(json[:accessors].drop(1).first(4).flat_map(&:keys)).not_to include(:min)
      # Viewers want normals of length one, and one for each vertex.
      expect((0..4).map(&read)).to match([[-1, 0, single, 2, 0, 0, 0, 3, 0], match([0, 0, 1, 0, 0.6, 0.8, 1, 0, 0].map { |value| be_within(1e-6).of(value) }), [0, 0, 1, 0.5, 0, 1], [1, 1, 1, 1, 0, 0.5, 1, 1, 0, 0.5, 1, 1], [2, 0, 1]])
      expect(json[:bufferViews].first(5).map { |view| view[:target] }).to eq([34_962] * 4 + [34_963])
      expect(json[:bufferViews].each_cons(2)).to all(satisfy { |one, two| two[:byteOffset] == (one[:byteOffset] + one[:byteLength] + 3) / 4 * 4 })
      expect(json[:materials]).to eq([
        { name: "ä", pbrMetallicRoughness: { baseColorFactor: [1, 0.5, 1, 0.5], metallicFactor: 0, roughnessFactor: 1 }, emissiveFactor: [0, 0, 0], alphaMode: "BLEND", doubleSided: false },
        { pbrMetallicRoughness: { baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 1 }, emissiveFactor: [0, 0, 0], alphaMode: "OPAQUE", doubleSided: false }
      ])
    end

    it "writes materials with their extensions and pictures" do
      png = Tessel::PNG.encode(Tessel::Image.new(1, 1, fill: "#ff0000"))
      Tessel::Image.new(8, 8, fill: "#00ff00").write("green.jpg")
      jpeg = File.binread("green.jpg")
      File.binwrite("red.png", png)
      red, green = %w[red.png green.jpg].map { |name| Riggle::TextureRef.new(path: name) }
      looks = [
        Riggle::Material.new(base_color_texture: red, metallic_roughness_texture: green, emissive_texture: red, normal_texture: green, emissive: [-0.5, 3, 6], base_color_factor: [-1, 1, 1, 1], alpha_mode: "MASK", alpha_cutoff: 0.2, metallic: 0.3, roughness: 0.4, double_sided: true),
        Riggle::Material.new(unlit: true, ior: 1.5, transmission: 0, emissive: [1, 0.5, 0], alpha_mode: "OPAQUE", base_color_factor: [1, 1, 1, 0.5], alpha_cutoff: 0.7, normal_texture: red, normal_scale: 2),
        Riggle::Material.new(ior: 1.2, transmission: 0.5, emissive: [0.75, 1.5, 0])
      ]
      shapes = looks.map { |look| Riggle::Primitive.new(positions: [vec(0, 0, 0)], mode: :points, material: look) }
      Riggle::GLB.write("a.glb", shapes)
      json, data = chunks("a.glb")
      expect(json[:images].map { |image| [image[:mimeType], data[*json[:bufferViews][image[:bufferView]].values_at(:byteOffset, :byteLength)]] }).to eq([["image/png", png], ["image/jpeg", jpeg]])
      expect(json[:bufferViews][json[:images][0][:bufferView]]).not_to have_key(:target)
      expect(json[:textures]).to eq([{ source: 0 }, { source: 1 }])
      one, two, three = json[:materials]
      expect(one).to eq(pbrMetallicRoughness: { baseColorFactor: [0, 1, 1, 1], baseColorTexture: { index: 0 }, metallicFactor: 0.3, roughnessFactor: 0.4, metallicRoughnessTexture: { index: 1 } }, emissiveTexture: { index: 0 },
                        emissiveFactor: [0, 0.5, 1], normalTexture: { index: 1, scale: 1 }, alphaMode: "MASK", alphaCutoff: 0.2, doubleSided: true, extensions: { KHR_materials_emissive_strength: { emissiveStrength: 6 } })
      expect(two).to include(emissiveFactor: [1, 0.5, 0], extensions: { KHR_materials_unlit: {} }, alphaMode: "OPAQUE", normalTexture: { index: 0, scale: 2 })
      expect(two).not_to have_key(:alphaCutoff)
      expect(three[:emissiveFactor]).to eq([0.5, 1, 0])
      expect(three[:extensions]).to eq(KHR_materials_emissive_strength: { emissiveStrength: 1.5 }, KHR_materials_ior: { ior: 1.2 }, KHR_materials_transmission: { transmissionFactor: 0.5 })
      expect(json[:extensionsUsed]).to contain_exactly("KHR_materials_emissive_strength", "KHR_materials_unlit", "KHR_materials_ior", "KHR_materials_transmission")
    end

    it "takes larger numbers for the indices of many vertices" do
      # The number 65535 has a meaning of its own.
      { 65_535 => [5123, "S<*"], 65_536 => [5125, "L<*"] }.each do |count, (component, code)|
        point = vec(0, 0, 0)
        Riggle::GLB.write("a.glb", [Riggle::Primitive.new(positions: [point] * count, indices: (0...count).to_a, mode: :points)])
        json, data = chunks("a.glb")
        accessor = json[:accessors].last
        expect([accessor[:componentType], accessor[:count]]).to eq([component, count])
        expect(data.byteslice(json[:bufferViews].last[:byteOffset], json[:bufferViews].last[:byteLength]).unpack(code)).to eq((0...count).to_a)
      end
    end

    it "names pictures that it cannot copy" do
      File.binwrite("odd.dat", "nothing")
      dot = ->(reference) { [Riggle::Primitive.new(positions: [vec(0, 0, 0)], mode: :points, material: Riggle::Material.new(base_color_texture: reference))] }
      { Riggle::TextureRef.new(path: "odd.dat") => "odd.dat", Riggle::TextureRef.new(path: "lost.png") => "lost.png", Riggle::TextureRef.new => "in the model" }.each do |reference, name|
        expect { Riggle::GLB.write("a.glb", dot.call(reference)) }.to output("Riggle: left out a texture that is missing or has an unknown format: #{name}\n").to_stderr
        json, = chunks("a.glb")
        expect([json[:images], json[:textures], json[:materials].first[:pbrMetallicRoughness][:baseColorTexture]]).to eq([nil, nil, nil])
      end
    end
  end

  describe "OBJ and MTL" do
    it "are written as other programs read them" do
      points = [vec(9, 9, 9), vec(0, 0.1, 0), vec(2, 0, 1e-7), vec(0, 2, 0)]
      up = [vec(0, 0, 1)] * 4
      uvs = [nil, nil, Riggle::Vec2.new(x: 1, y: 0.25), Riggle::Vec2.new(x: 0, y: 1)]
      look = Riggle::Material.new(name: " wet\n paint ", base_color_factor: [1, 0.5, 0.25, 0.75], metallic: 0.5, roughness: 0.125, emissive: [0, 1, 2])
      parts = [
        Riggle::Primitive.new(positions: points, normals: up, uvs: uvs, indices: [2, 1, 3, 3, 1, 2], material: look, colors: [nil, nil, *[Riggle::Color.new(r: 0, g: 0.5, b: 1, a: 1)] * 2]),
        Riggle::Primitive.new(positions: points.last(3), normals: up.first(3)),
        Riggle::Primitive.new(positions: points.last(3), uvs: uvs.last(3), normals: [nil, *up.first(2)]),
        Riggle::Primitive.new(positions: points.last(2), uvs: uvs.last(2), mode: :points, material: Riggle::Material.new(name: "wet paint")),
        Riggle::Primitive.new(positions: points.last(2), uvs: uvs.last(2), normals: up.first(2), mode: :lines, material: Riggle::Material.new(name: "wet paint")),
        Riggle::Primitive.new(positions: points.last(3), normals: up.first(3), material: look)
      ]
      Riggle::OBJ.write("a.obj", parts)
      expect(File.read("a.obj")).to eq(<<~OBJ)
        # Written by Riggle
        mtllib a.mtl
        usemtl wet paint
        v 2 0 1e-07 0 0.5 1
        v 0 0.1 0 1 1 1
        v 0 2 0 0 0.5 1
        vt 1 0.75
        vt 0 0
        vt 0 0
        vn 0 0 1
        vn 0 0 1
        vn 0 0 1
        f 1/1/1 2/2/2 3/3/3
        f 3/3/3 2/2/2 1/1/1
        usemtl default
        v 0 0.1 0
        v 2 0 1e-07
        v 0 2 0
        vn 0 0 1
        vn 0 0 1
        vn 0 0 1
        f 4//4 5//5 6//6
        usemtl default
        v 0 0.1 0
        v 2 0 1e-07
        v 0 2 0
        vt 0 0
        vt 1 0.75
        vt 0 0
        f 7/4 8/5 9/6
        usemtl wet paint_2
        v 2 0 1e-07
        v 0 2 0
        p 10
        p 11
        usemtl wet paint_3
        v 2 0 1e-07
        v 0 2 0
        vt 1 0.75
        vt 0 0
        l 12/7 13/8
        usemtl wet paint
        v 0 0.1 0
        v 2 0 1e-07
        v 0 2 0
        vn 0 0 1
        vn 0 0 1
        vn 0 0 1
        f 14//7 15//8 16//9
      OBJ
      expect(File.read("a.mtl")).to eq(<<~MTL)
        newmtl wet paint
        Kd 1 0.5 0.25
        d 0.75
        Ke 0 1 2
        Pm 0.5
        Pr 0.125

        newmtl default
        Kd 1 1 1
        d 1

        newmtl wet paint_2
        Kd 1 1 1
        d 1

        newmtl wet paint_3
        Kd 1 1 1
        d 1
      MTL
    end

    it "copy the pictures of a model" do
      Tessel::Image.new(1, 1, fill: "#ff0000").write("red.png")
      Tessel::Image.new(8, 8, fill: "#00ff00").write("green.jpg")
      red, green, lost = %w[red.png green.jpg lost.png].map { |name| Riggle::TextureRef.new(path: name) }
      looks = [Riggle::Material.new(name: "a", base_color_texture: lost, emissive_texture: green, normal_texture: red), Riggle::Material.new(name: "b", base_color_texture: red)]
      Dir.mkdir("out")
      expect { Riggle::OBJ.write("out/a.obj", looks.map { |look| Riggle::Primitive.new(positions: [vec(0, 0, 0)], mode: :points, material: look) }) }.to output(/lost\.png/).to_stderr
      expect(File.read("out/a.mtl")).to eq("newmtl a\nKd 1 1 1\nd 1\nmap_Ke a_1.jpg\nnorm a_2.png\n\nnewmtl b\nKd 1 1 1\nd 1\nmap_Kd a_2.png\n")
      expect(%w[out/a_1.jpg out/a_2.png].map { |name| File.binread(name) }).to eq(%w[green.jpg red.png].map { |name| File.binread(name) })
    end
  end

  describe "colors" do
    # The byte 188 of a screen is half of the light: ((188 / 255 + 0.055) / 1.055) ** 2.4 = 0.503.
    let(:scan) { load("scan.ply", "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar alpha\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0 188 0 255 128\n1 0 0 10 10 10 255\n0 1 0 255 255 255 255\n3 0 1 2\n") }

    def seen(scene) = scene.world_primitives.first.colors.map { |color| color.to_a.map { |value| (value * 255).round } }

    it "makes the colors of a scan linear in a GLB file, and the other way round" do
      scan.write_glb("scan.glb")
      linear = Riggle.load("scan.glb")
      expect([scan.linear_colors, linear.linear_colors]).to eq([false, true])
      expect(linear.world_primitives.first.colors.map(&:to_a)).to match([
        [be_within(0.001).of(0.5029), 0, 1, be_within(0.003).of(0.5)], [be_within(1e-5).of(10 / 255.0 / 12.92)] * 3 + [1], [1, 1, 1, 1]
      ])
      linear.simplify(1).write_ply("back.ply")
      scan.write_ply("same.ply")
      %w[back.ply same.ply].each { |name| expect(seen(Riggle.load(name))).to eq(seen(scan)) }
    end

    it "converts materials, and leaves models without a file as they are" do
      material = Riggle::Material.new(name: "a", base_color_factor: [0.5, 0, 1, 0.5], emissive: [0.5, 2, 0])
      shape = Riggle.mesh([[0, 0, 0], [1, 0, 0], [0, 1, 0]], [[0, 1, 2]], material: material)
      expect(shape.linear_colors).to be_nil
      shape.write_glb("a.glb")
      model = Riggle.load("a.glb")
      expect([model.materials.first.base_color_factor, model.materials.first.emissive]).to eq([[0.5, 0, 1, 0.5], [0.5, 2, 0]])
      model.write_obj("a.obj")
      look = Riggle.load("a.obj").materials.first
      # A half is 0.7354 on a screen: 1.055 * 0.5 ** (1 / 2.4) - 0.055.
      expect(look.base_color_factor).to match([be_within(1e-4).of(0.7354), 0, be_within(1e-9).of(1), 0.5])
      expect(look.emissive).to eq([0.5, 2, 0])
      expect(model.materials.first.base_color_factor).to eq([0.5, 0, 1, 0.5])
    end
  end

  describe "RBGL buffers" do
    before { require "riggle/rbgl" }

    let(:full) do
      Riggle::Primitive.new(positions: [vec(1, 2, 3), vec(4, 5, 6)], normals: [vec(0, 1, 0), vec(1, 0, 0)], uvs: [Riggle::Vec2.new(x: 0.25, y: 0.5), nil],
                            colors: [Riggle::Color.new(r: 0.1, g: 0.2, b: 0.3, a: 0.4), nil], indices: [1, 0, 1])
    end

    it "hold what a primitive has" do
      vertices, indices = full.to_rbgl
      expect(vertices.layout.attributes.keys).to eq(%i[position normal uv color])
      expect([0, 1].map { |index| vertices.get_vertex(index).values.map(&:to_a) }).to eq([[[1, 2, 3], [0, 1, 0], [0.25, 0.5], [0.1, 0.2, 0.3, 0.4]], [[4, 5, 6], [1, 0, 0], [0, 0], [1, 1, 1, 1]]])
      expect([vertices.vertex_count, indices.indices]).to eq([2, [1, 0, 1]])
      %i[normals uvs colors].zip(%i[normal uv color]).each do |attribute, name|
        part = full.dup.tap { |copy| copy[attribute] = nil }
        expect { expect(part.to_rbgl.first.layout.attributes.keys).to eq(%i[position normal uv color] - [name]) }.not_to output.to_stderr
      end
      expect(Riggle::Primitive.new(positions: full.positions).to_rbgl.last.indices).to eq([0, 1])
    end

    it "have the layout that the caller chooses" do
      { position_only: %i[position], position_color: %i[position color], position_normal_uv: %i[position normal uv], position_normal_uv_color: %i[position normal uv color] }.each do |layout, names|
        expect { expect(full.to_rbgl(layout: layout).first.layout.attributes.keys).to eq(names) }.not_to output.to_stderr
        bare = Riggle::Primitive.new(positions: full.positions)
        missing = names - [:position]
        expected = missing.empty? ? "" : "Riggle::RBGL: filling missing attributes: #{missing.join(", ")}\n"
        expect { expect(bare.to_rbgl(layout: layout).first.get_vertex(1).values.map(&:to_a)).to eq([[4, 5, 6], *{ normal: [0, 0, 1], uv: [0, 0], color: [1, 1, 1, 1] }.values_at(*missing)]) }.to output(expected).to_stderr
        expect { bare.to_rbgl(layout: layout, warnings: false) }.not_to output.to_stderr
      end
      own = RBGL::Engine::VertexLayout.new { attribute :color, 4; attribute :position, 3 }
      expect(full.to_rbgl(layout: own).first.get_vertex(0).values.map(&:to_a)).to eq([[0.1, 0.2, 0.3, 0.4], [1, 2, 3]])
      expect { full.to_rbgl(layout: "auto") }.to raise_error(ArgumentError, "layout must be an RBGL vertex layout")
      expect { full.to_rbgl(layout: RBGL::Engine::VertexLayout.new { attribute :tangent, 4 }) }.to raise_error(ArgumentError, "unsupported RBGL vertex attribute: tangent")
    end
  end
end
