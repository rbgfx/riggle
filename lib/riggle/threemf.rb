# frozen_string_literal: true

require "cgi/escape"
require_relative "zip"

module Riggle
  # The format of most programs for 3D printers: a ZIP archive with meshes in XML. All lengths are in millimeters.
  module ThreeMF
    CORE = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
    MATERIALS = "http://schemas.microsoft.com/3dmanufacturing/material/2015/02"
    MODEL = "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"
    # A few lines of XML can ask for billions of parts.
    MOST_PARTS = 100_000
    # An image whose transparent parts show the color of the layer below.
    class LayeredImage < EncodedImage
      def initialize(bytes, name, color)
        super(bytes, name)
        @color = color.map { |value| (value * 255).round }
      end

      # The file alone does not look like this image.
      def bytes = nil

      def decode = super&.then { |image| Tessel::Image.new(image.width, image.height, fill: @color).tap { |layered| layered.blit(image, 0, 0) } }
    end
    private_constant :LayeredImage

    # What a corner of a triangle looks like. A texture is the path of an image, and maybe the color below it.
    Look = Struct.new(:name, :color, :texture, :uv)
    # Triangles are the numbers of three vertices, and maybe of a group of looks and the places of the corners in it.
    # Components are the path of a file, the number of a shape in it, and a matrix.
    Shape = Struct.new(:name, :group, :place, :positions, :triangles, :components)
    private_constant :CORE, :MATERIALS, :MODEL, :MOST_PARTS, :Look, :Shape

    # One XML file of the archive.
    class Document
      UNITS = { "micron" => 0.001, "millimeter" => 1.0, "centimeter" => 10.0, "inch" => 25.4, "foot" => 304.8, "meter" => 1000.0 }.freeze
      # The prefix, name, and attributes of a start tag. Comments and all other markup match without a name.
      TAG = %r{<(?:!--.*?-->|!\[CDATA\[.*?\]\]>|[?!/][^>]*>|(?:([\w.-]+):)?([\w.-]+)((?:[^>"']++|"[^"]*"|'[^']*')*+)>)}m
      ATTRIBUTE = /(?:[\w.-]+:)?([\w.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/
      # Most lines of a file look like these.
      VERTEX = /\A\s+x="([^"]*)"\s+y="([^"]*)"\s+z="([^"]*)"/
      TRIANGLE = %r{\A\s+v1="(\d+)"\s+v2="(\d+)"\s+v3="(\d+)"(?:\s+pid="(\d+)"\s+p1="(\d+)"(?:\s+p2="(\d+)"\s+p3="(\d+)")?)?\s*/?\z}
      private_constant :UNITS, :TAG, :ATTRIBUTE, :VERTEX, :TRIANGLE

      attr_reader :unit, :shapes, :items

      def self.attributes(text) = text.scan(ATTRIBUTE).to_h { |name, double, single| [name, CGI.unescapeHTML(double || single)] }

      def initialize(xml, path)
        @path = path
        @shapes, @groups, @textures, @items = {}, {}, {}, []
        xml.dup.force_encoding(Encoding::UTF_8).scrub.scan(TAG) do |prefix, name, rest|
          next unless name

          if @core.nil? then start(name, rest)
          elsif prefix.to_s == @core then core(name, rest)
          else extension(name, rest)
          end
        end
        raise ArgumentError, "#{path} in the 3MF file is not a model" unless @core
      end

      # Returns the looks of the corners of a triangle: none, one for all, or three.
      def looks(shape, triangle)
        _, _, _, group, *places = triangle
        group, places = shape.group, [shape.place] if group.nil? && places.empty?
        group ||= shape.group
        looks = @groups[group] or return []

        places.map { |place| looks[place] || raise(ArgumentError, "a triangle of the 3MF file has a color that is missing") }
      end

      private

      def attributes(text) = self.class.attributes(text)

      def start(name, rest)
        return unless name == "model"

        @core = rest[/\sxmlns:([\w.-]+)\s*=\s*["']#{Regexp.escape(CORE)}["']/, 1] || ""
        unit = attributes(rest).fetch("unit", "millimeter")
        @unit = UNITS.fetch(unit) { raise ArgumentError, "unknown unit of a 3MF file: #{unit}" }
      end

      def core(name, rest)
        case name
        when "vertex"
          x, y, z = (rest.match(VERTEX)&.captures || attributes(rest).values_at("x", "y", "z")).map { |text| number(text) }
          @shape&.positions&.push(Vec3.new(x: x, y: y, z: z))
        when "triangle" then @shape&.triangles&.push(triangle(rest))
        when "object"
          values = attributes(rest)
          @shape = @shapes[values["id"]] = Shape.new(values["name"], values["pid"], values["pindex"].to_i, [], [], [])
        when "component" then @shape&.components&.push(part(rest))
        when "item" then @items << part(rest)
        when "basematerials" then group(rest)
        when "base" then attributes(rest).then { |values| look(name: values["name"], color: color(values["displaycolor"])) }
        else extension(name, rest)
        end
      end

      # The colors and textures of the materials extension.
      def extension(name, rest)
        case name
        when "colorgroup", "compositematerials" then group(rest)
        when "color" then look(color: color(attributes(rest)["color"]))
        when "texture2d" then attributes(rest).then { |values| @textures[values["id"]] = values["path"] }
        when "texture2dgroup"
          group(rest)
          @texture = [@textures[attributes(rest)["texid"]]]
        when "tex2coord" then attributes(rest).then { |values| look(texture: @texture, uv: [number(values["u"]), 1.0 - number(values["v"])]) }
        when "composite" then composite(attributes(rest)["values"].to_s.split.map { |value| number(value) })
        when "multiproperties"
          group(rest)
          values = attributes(rest)
          @layers = values["pids"].to_s.split.map { |number| @groups[number] || [] }
          @blending = values["blendmethods"].to_s.split
        when "multi" then multiple(attributes(rest)["pindices"].to_s.split.map(&:to_i))
        end
      end

      def group(rest)
        values = attributes(rest)
        @group = @groups[values["id"]] = []
        # The materials that a composite mixes.
        @mixed = values["matindices"].to_s.split.map { |place| @groups[values["matid"]]&.at(place.to_i) }
      end

      def look(name: nil, color: nil, texture: nil, uv: nil) = @group&.push(Look.new(name, color, texture, uv))

      def composite(shares)
        colors = shares.zip(@mixed).filter_map { |share, look| [share, look.color] if look&.color }
        total = colors.sum(&:first)
        look(color: total.positive? ? Array.new(4) { |channel| colors.sum { |share, color| share * color[channel] } / total } : nil)
      end

      # A layer covers the ones before, or multiplies them.
      def multiple(places)
        looks = @layers.each_with_index.map { |layer, index| layer[places[index] || 0] }
        top = looks.each_with_index.reduce(nil) do |below, (above, index)|
          next below || above unless below && above
          if @blending[index - 1] != "multiply"
            next above unless above.texture

            next Look.new(nil, nil, [above.texture.first, below.color || below.texture&.last], above.uv)
          end

          color = [below.color, above.color].compact.transpose.map { |values| values.reduce(:*) }
          Look.new(below.name, (color if color.any?), above.texture || below.texture, above.uv || below.uv)
        end
        @group&.push(top || Look.new)
      end

      def part(rest)
        values = attributes(rest)
        [values["path"] || @path, values["objectid"], matrix(values["transform"])]
      end

      # A file has the columns of the matrix one after the other, without the last row.
      def matrix(text)
        return Mat4.identity unless text

        numbers = text.split.map { |value| number(value) }
        raise ArgumentError, "a transform of a 3MF file needs 12 numbers, got #{numbers.length}" unless numbers.length == 12

        Mat4.new([0, 1, 2].flat_map { |row| [0, 3, 6, 9].map { |column| numbers[column + row] } } + [0.0, 0.0, 0.0, 1.0])
      end

      def triangle(rest)
        a, b, c, group, *places = rest.match(TRIANGLE)&.captures
        unless a
          values = attributes(rest)
          a, b, c = values.values_at("v1", "v2", "v3").map { |text| text.to_s.match?(/\A\d+\z/) ? text : raise(ArgumentError, "invalid triangle in the 3MF file") }
          group, *places = values.values_at("pid", "p1", "p2", "p3")
        end
        one, two, three = places
        return [a.to_i, b.to_i, c.to_i] unless one
        return [a.to_i, b.to_i, c.to_i, group, one.to_i] unless two && three && (one != two || two != three)

        [a.to_i, b.to_i, c.to_i, group, one.to_i, two.to_i, three.to_i]
      end

      def color(text)
        bytes = text.to_s[/\A\s*#(\h{6}(?:\h{2})?)\s*\z/, 1] or raise ArgumentError, "invalid color of a 3MF file: #{text.inspect}"
        values = [bytes].pack("H*").unpack("C*").map { |byte| byte / 255.0 }
        values.length == 3 ? [*values, 1.0] : values
      end

      def number(text)
        value = Float(text, exception: false)
        value&.finite? ? value : raise(ArgumentError, "invalid number in the 3MF file: #{text.inspect}")
      end
    end
    private_constant :Document

    # Builds the nodes and meshes of a scene from the documents of an archive.
    class Builder
      def initialize(data, normals)
        @data, @normals = data, normals
        @entries = Zip.entries(data)
        @documents = Hash.new { |known, path| known[path] = Document.new(read(path), path) }
        @nodes, @meshes, @materials, @images = [], {}, {}, {}
      end

      def scene
        root = @documents[main_path]
        raise ArgumentError, "the 3MF file has nothing to build" if root.items.empty?

        size = Mat4.trs(Vec3.new(x: 0, y: 0, z: 0), Quat.new(x: 0, y: 0, z: 0, w: 1), Vec3.new(x: root.unit, y: root.unit, z: root.unit))
        top = root.items.map { |path, number, matrix| add(path, number, size * matrix, []) }
        raise ArgumentError, "the 3MF file has no triangles" if @meshes.empty?

        Scene.new(meshes: @meshes.values, nodes: @nodes, materials: @materials.values, scenes: [SubScene.new(nodes: top)], linear_colors: false)
      end

      private

      def read(path) = Zip.read(@data, @entries[path.delete_prefix("/")] || raise(ArgumentError, "the 3MF file has no #{path}"))

      def main_path
        links = @entries.key?("_rels/.rels") ? read("_rels/.rels").scan(/<(?:[\w.-]+:)?Relationship\s[^>]*>/).map { |tag| Document.attributes(tag) } : []
        links.find { |link| link["Type"] == MODEL }&.fetch("Target", nil) || "3D/3dmodel.model"
      end

      # Returns the index of a new node for a shape and its components.
      def add(path, number, matrix, parents)
        key = [path.delete_prefix("/"), number]
        shape = @documents[key.first].shapes[number] or raise ArgumentError, "the 3MF file has no object #{number}"
        raise ArgumentError, "object #{number} of the 3MF file contains itself" if parents.include?(key)
        raise ArgumentError, "the 3MF file has more than #{MOST_PARTS} parts" if @nodes.length >= MOST_PARTS

        node = Node.new(name: shape.name, matrix: matrix, mesh: mesh(key, shape), children: [])
        @nodes << node
        index = @nodes.length - 1
        shape.components.each { |part, id, place| node.children << add(part, id, place, [*parents, key]) }
        index
      end

      def mesh(key, shape)
        @meshes[key] ||= Mesh.new(name: shape.name, primitives: primitives(@documents[key.first], shape)) if shape.triangles.any?
      end

      # Each material and texture makes a primitive of its own. Colors without a name become colors of the vertices
      # when there are several, because scans have thousands of them.
      def primitives(document, shape)
        raise ArgumentError, "a triangle of the 3MF file has a vertex that is missing" if shape.triangles.any? { |a, b, c| [a, b, c].max >= shape.positions.length }

        groups = shape.triangles.group_by { |triangle| triangle.length == 3 ? nil : triangle.drop(3) }
        found = groups.map { |look, triangles| [document.looks(shape, look ? triangles.first : [0, 0, 0]), triangles] }
        single = found.length == 1
        flat, varied = found.partition { |looks, _| looks.uniq.length < 2 && looks.none?(&:uv) && (single || looks.empty? || looks.first.name) }
        parts = flat.group_by { |looks, _| looks.first }.map { |look, same| plain(shape, look, same.flat_map(&:last)) }
        parts += varied.group_by { |looks, _| looks.filter_map(&:texture).first }.map { |texture, same| detailed(shape, texture, same) }
        Normals.shade(parts, @normals)
        parts
      end

      def plain(shape, look, triangles)
        indices = triangles.flat_map { |a, b, c| [a, b, c] }
        used = indices.uniq
        return Primitive.new(positions: shape.positions, indices: indices, material: material(look)) if used.length == shape.positions.length

        places = used.each_with_index.to_h
        Primitive.new(positions: shape.positions.values_at(*used), indices: places.values_at(*indices), material: material(look))
      end

      # The corners of a triangle have their own colors or places in an image. A corner is the number of its look times
      # the number of positions, plus its position.
      def detailed(shape, texture, same)
        count = shape.positions.length
        numbers, places = {}, {}
        indices = same.flat_map do |looks, triangles|
          one, two, three = looks.map { |look| (numbers[look] ||= numbers.length) * count }
          triangles.flat_map { |a, b, c| [places[one + a] ||= places.length, places[(two || one) + b] ||= places.length, places[(three || one) + c] ||= places.length] }
        end
        colors = numbers.keys.map { |look| Color.new(**%i[r g b a].zip(look.color || [1.0] * 4).to_h) } if numbers.keys.any?(&:color)
        uvs = numbers.keys.map { |look| Vec2.new(x: look.uv&.first || 0.0, y: look.uv&.last || 0.0) } if texture
        Primitive.new(
          positions: places.keys.map { |corner| shape.positions[corner % count] }, indices: indices, material: material(Look.new(nil, nil, texture)),
          colors: colors && places.keys.map { |corner| colors[corner / count] }, uvs: uvs && places.keys.map { |corner| uvs[corner / count] }
        )
      end

      def material(look)
        return unless look

        @materials[look] ||= Material.new(name: look.name, base_color_factor: look.color || [1.0] * 4, base_color_texture: look.texture && image(look.texture))
      end

      def image(texture)
        @images[texture] ||= begin
          path, below = texture
          raise ArgumentError, "a texture of the 3MF file is missing" unless path

          TextureRef.new(image: below ? LayeredImage.new(read(path), path, below) : EncodedImage.new(read(path), path))
        end
      end
    end
    private_constant :Builder

    module_function

    def load(path, normals: :keep) = Builder.new(File.binread(path), normals).scene

    # Writes the triangles as one object, because programs for printers move and check each object on its own.
    # Corners at the same place become one vertex, so that closed models stay closed.
    def write(path, primitives)
      vertices, colors, bases = {}, {}, {}
      drawn = primitives.select { |primitive| primitive.mode == :triangles }
      colored = drawn.any? { |primitive| primitive.material || primitive.colors }
      triangles = drawn.flat_map do |primitive|
        numbers = primitive.positions.map { |position| vertices[vertex(position)] ||= vertices.length }
        looks = colored ? looks(primitive, colors, bases) : ->(_) {}
        (primitive.indices || (0...numbers.length).to_a).each_slice(3).filter_map do |corners|
          a, b, c = numbers.values_at(*corners)
          %(<triangle v1="#{a}" v2="#{b}" v3="#{c}"#{looks.call(corners)}/>\n) unless a == b || b == c || c == a
        end
      end
      raise ArgumentError, "there are no triangles to write" if triangles.empty?

      Zip.write(path, {
        "[Content_Types].xml" => %(<?xml version="1.0" encoding="UTF-8"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>\n),
        "_rels/.rels" => %(<?xml version="1.0" encoding="UTF-8"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="#{MODEL}"/></Relationships>\n),
        "3D/3dmodel.model" => document(vertices.keys, triangles, colors.keys, bases.keys)
      })
      path
    end

    def document(vertices, triangles, colors, bases)
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="#{CORE}" xmlns:m="#{MATERIALS}">
        <metadata name="Application">Riggle #{VERSION}</metadata>
        <resources>
        #{%(<basematerials id="1">\n#{bases.join}</basematerials>\n) if bases.any?}#{%(<m:colorgroup id="2">\n#{colors.join}</m:colorgroup>\n) if colors.any?}<object id="3" type="model"#{%( pid="#{bases.any? ? 1 : 2}" pindex="0") if bases.any? || colors.any?}><mesh>
        <vertices>
        #{vertices.join}</vertices>
        <triangles>
        #{triangles.join}</triangles>
        </mesh></object>
        </resources>
        <build><item objectid="3"/></build>
        </model>
      XML
    end
    private_class_method :document

    def vertex(position)
      raise ArgumentError, "the model has a point that is not finite" unless position.to_a.all? { |value| value.to_f.finite? }

      # Adding 0 turns -0 into 0.
      format(%(<vertex x="%.9g" y="%.9g" z="%.9g"/>\n), *position.to_a.map { |value| value + 0.0 })
    end
    private_class_method :vertex

    # Returns a method that writes the look of a triangle, and collects the colors and materials.
    def looks(primitive, colors, bases)
      factor = primitive.material&.base_color_factor || [1, 1, 1, 1]
      if primitive.colors
        places = primitive.colors.map do |color|
          colors[%(<m:color color="#{hex((color&.to_a || [1, 1, 1, 1]).zip(factor).map { |value, other| value * other })}"/>\n)] ||= colors.length
        end
        return ->(corners) { format(%( pid="2" p1="%d" p2="%d" p3="%d"), *places.values_at(*corners)) }
      end
      name = primitive.material&.name.to_s.scrub.gsub(/[[:cntrl:]]/, " ")
      place = bases[%(<base name="#{CGI.escapeHTML(name.empty? ? "default" : name)}" displaycolor="#{hex(factor)}"/>\n)] ||= bases.length
      text = %( pid="1" p1="#{place}")
      ->(_) { text }
    end
    private_class_method :looks

    def hex(color)
      bytes = color.map { |value| (value.to_f.clamp(0, 1) * 255).round }
      bytes.pop if bytes[3] == 255
      format("##{"%02X" * bytes.length}", *bytes)
    end
    private_class_method :hex
  end
end
