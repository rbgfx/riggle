# frozen_string_literal: true

module Riggle
  # Triangles without a material. Corners at the same place become one vertex.
  module STL
    module_function

    HEADER_SIZE = 84
    FACET_SIZE = 50
    private_constant :HEADER_SIZE, :FACET_SIZE

    def load(path, normals: :keep)
      data = File.binread(path)
      positions, indices = binary?(data) ? weld(binary_corners(data)) { |bytes| bytes.unpack("e3") } : weld(text_corners(data)) { |text| numbers(text) }
      primitive = Primitive.new(positions: positions, indices: indices)
      Normals.shade([primitive], normals)
      Scene.new(meshes: [Mesh.new(name: File.basename(path), primitives: [primitive])])
    end

    # Writes the triangles of the primitives as a binary file. Triangles without an area have no normal.
    def write(path, primitives)
      facets = primitives.select { |primitive| primitive.mode == :triangles }.flat_map do |primitive|
        corners = primitive.indices ? primitive.positions.values_at(*primitive.indices) : primitive.positions
        corners.each_slice(3).map do |a, b, c|
          [(b - a).cross(c - a).normalize, a, b, c].flat_map(&:to_a).pack("e12x2")
        end
      end
      raise ArgumentError, "there are no triangles to write" if facets.empty?

      File.binwrite(path, ["Written by Riggle", facets.length].pack("a80L<") + facets.join)
      path
    end

    # Some programs start the header of a binary file with "solid" too, so the length decides first.
    def binary?(data)
      return true if data.bytesize >= HEADER_SIZE && data.bytesize == binary_size(data)

      !(data.match?(/\A(?:\xEF\xBB\xBF)?\s*solid\b/in) && data.match?(/^[ \t]*(?:facet|endsolid)\b/in))
    end
    private_class_method :binary?

    def binary_size(data) = HEADER_SIZE + data.unpack1("L<", offset: HEADER_SIZE - 4) * FACET_SIZE
    private_class_method :binary_size

    # Returns the 12 bytes of each corner, which are faster to look up than numbers.
    def binary_corners(data)
      raise ArgumentError, "not an STL file" if data.bytesize < HEADER_SIZE
      raise ArgumentError, "STL file is truncated" if data.bytesize < binary_size(data)

      Array.new((binary_size(data) - HEADER_SIZE) / FACET_SIZE) do |index|
        data.unpack("a12a12a12", offset: HEADER_SIZE + index * FACET_SIZE + 12)
      end.flatten
    end
    private_class_method :binary_corners

    def text_corners(data)
      corners = data.scan(/^[ \t]*vertex[ \t]+\K[^\r\n]+/in)
      raise ArgumentError, "STL facets need three vertices each" unless corners.length == data.scan(/^[ \t]*facet\b/in).length * 3

      corners
    end
    private_class_method :text_corners

    def numbers(text)
      fields = text.split
      raise ArgumentError, "invalid STL vertex: #{text}" unless fields.length == 3

      fields.map { |field| Float(field) }
    end
    private_class_method :numbers

    def weld(corners)
      vertices = {}
      points = {}
      indices = corners.map do |corner|
        vertices[corner] ||= begin
          x, y, z = yield corner
          raise ArgumentError, "STL vertices must be finite" unless x.finite? && y.finite? && z.finite?

          points[Vec3.new(x: x, y: y, z: z)] ||= points.length
        end
      end
      [points.keys, indices]
    end
    private_class_method :weld
  end
end
