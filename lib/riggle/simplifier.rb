# frozen_string_literal: true

module Riggle
  # Removes the triangles that a shape needs least, with the quadric error metric of Garland and Heckbert.
  # A vertex always moves onto one of its neighbors, so the texture coordinates, colors, and normals stay those of the model.
  module Simplifier
    # A change from black to white counts like a dent of this part of the model's radius.
    COLOR = 0.05
    # An open edge moves less easily than a surface, because nothing hides the gap.
    BORDER = 10.0
    # Among equal choices, the nearest neighbor leaves the best triangles.
    LENGTH = 1e-6
    private_constant :COLOR, :BORDER, :LENGTH

    module_function

    # Returns primitives that have together at most the number of triangles, or as few as the shape allows.
    def simplify(primitives, triangles)
      raise ArgumentError, "the number of triangles must be a positive integer, got #{triangles.inspect}" unless triangles.is_a?(Integer) && triangles.positive?

      solid = primitives.select { |primitive| primitive.mode == :triangles }
      return primitives if solid.sum { |primitive| (primitive.indices || primitive.positions).length / 3 } <= triangles

      surface = Surface.new(solid)
      surface.reduce(triangles)
      kept = solid.zip(surface.corners).to_h.compare_by_identity
      primitives.filter_map { |primitive| kept.key?(primitive) ? pick(primitive, kept[primitive]) : primitive }
    end

    # Returns a primitive of some corners, without the vertices that nothing uses.
    def pick(primitive, corners)
      return if corners.empty?

      picked = keep(primitive, corners)
      return picked unless faceted?(primitive)

      # On a flat part, the triangles still share their vertices.
      Normals.flat(picked, picked.indices.each_slice(3))
      values = [picked.positions, picked.uvs, picked.colors, picked.joints, picked.weights, *picked.targets&.map(&:positions)].compact
      places = {}
      keep(picked, picked.normals.map.with_index { |normal, index| places[[normal.to_a.map { |value| (value * 1e6).round }, *values.map { |list| list[index] }]] ||= index })
    end
    private_class_method :pick

    def keep(primitive, corners)
      used = corners.uniq
      places = used.each_with_index.to_h
      picked = primitive.dup
      %i[positions normals uvs colors joints weights].each { |name| picked[name] = picked[name]&.values_at(*used) }
      picked.targets = picked.targets&.map { |target| MorphTarget.new(positions: target.positions&.values_at(*used), normals: target.normals&.values_at(*used)) }
      picked.indices = corners.map { |corner| places[corner] }
      picked
    end
    private_class_method :keep

    # Triangles that each have one normal need new ones.
    def faceted?(primitive)
      normals = primitive.normals
      normals && (primitive.indices || (0...primitive.positions.length)).each_slice(3).all? { |a, b, c| c.nil? || (normals[a] == normals[b] && normals[b] == normals[c]) }
    end
    private_class_method :faceted?

    # The triangles of all primitives as one surface, so that no gaps open between materials.
    # A corner is the number of a vertex in the files, and a point is what all corners at one place share.
    class Surface
      def initialize(primitives)
        @starts = []
        @owners = []
        positions = []
        uvs = []
        colors = []
        normals = []
        primitives.each_with_index do |primitive, owner|
          @starts << positions.length
          count = primitive.positions.length
          positions.concat(primitive.positions)
          @owners.concat([owner] * count)
          uvs.concat(primitive.uvs || [nil] * count)
          colors.concat(primitive.colors || [nil] * count)
          normals.concat(primitive.normals || [nil] * count)
        end
        @uvs, @colors, @normals = uvs, colors, normals
        weld(positions)
        connect(primitives)
        measure
      end

      # Returns the vertices of the triangles that are left, for each primitive.
      def corners
        lists = @starts.map { [] }
        @faces.each do |face|
          next unless face

          owner = @owners[face[3]]
          start = @starts[owner]
          lists[owner].push(face[3] - start, face[4] - start, face[5] - start)
        end
        lists
      end

      def reduce(target)
        patient = true
        while @count > target
          candidates = cheapest
          break if candidates.empty?

          # Each round takes only cheap steps, and every point moves at most once in it.
          limit = patient ? candidates[[(@count - target) / 2, candidates.length / 3].min][0] * 1.5 : Float::INFINITY
          before = @count
          moved = {}
          candidates.each do |cost, point|
            break if cost > limit || @count <= target
            next if moved[point]

            goal = neighbors(point).filter_map { |other| [cost(point, other), other] unless moved[other] }.sort
                                   .find { |price, other| price <= limit && collapse(point, other) }
            moved[point] = moved[goal[1]] = true if goal
          end
          break if @count == before && !patient

          patient = @count < before
        end
      end

      private

      # Calculated points rarely meet exactly.
      def weld(positions)
        bounds = Bounds.around(positions)
        center = bounds.center
        scale = 1.0 / [bounds.radius, Float::MIN * 1e10].max
        places = {}
        @xs, @ys, @zs, @tints = [], [], [], []
        @points = positions.each_with_index.map do |position, corner|
          x, y, z = (position.x - center.x) * scale, (position.y - center.y) * scale, (position.z - center.z) * scale
          places[[(x * 1e6).round, (y * 1e6).round, (z * 1e6).round]] ||= begin
            @xs << x
            @ys << y
            @zs << z
            @tints << @colors[corner]&.to_a&.first(3)
            @xs.length - 1
          end
        end
      end

      # A face holds three points and their corners.
      def connect(primitives)
        @faces = []
        primitives.zip(@starts) do |primitive, start|
          (primitive.indices || (0...primitive.positions.length)).each_slice(3) do |a, b, c|
            next unless c

            face = [@points[a + start], @points[b + start], @points[c + start], a + start, b + start, c + start]
            @faces << face unless face[0] == face[1] || face[1] == face[2] || face[2] == face[0]
          end
        end
        @count = @faces.length
        @around = Array.new(@xs.length) { [] }
        @faces.each_with_index { |face, index| 3.times { |side| @around[face[side]] << index } }
      end

      # Sums up the planes around each point. The planes across open edges and the edges of textures keep their outline.
      def measure
        @quadrics = Array.new(@xs.length * 10, 0.0)
        @areas = Array.new(@xs.length, 0.0)
        @border = {}
        @fixed = {}
        edges = {}
        @faces.each_with_index do |face, index|
          x, y, z = normal(face[0], face[1], face[2])
          double = Math.sqrt(x * x + y * y + z * z)
          next if double.zero?

          x, y, z = x / double, y / double, z / double
          3.times do |side|
            @areas[face[side]] += double
            plane(face[side], face[0], x, y, z, double)
          end
          3.times do |side|
            from, to = face[side], face[(side + 1) % 3]
            key = from < to ? from * @xs.length + to : to * @xs.length + from
            use = index * 3 + side
            case first = edges[key]
            when nil then edges[key] = use
            when :closed then @fixed[from] = @fixed[to] = true
            else
              edges[key] = :closed
              join(first, face, side)
            end
          end
        end
        edges.each_value do |use|
          next if use == :closed

          face, side = @faces[use / 3], use % 3
          @border[face[side]] = @border[face[(side + 1) % 3]] = true
          fence(face, face[side], face[(side + 1) % 3], BORDER)
        end
      end

      # Checks the two sides of an edge. Neighbors that face opposite sides have no common inside.
      def join(use, second, other)
        first, side = @faces[use / 3], use % 3
        from, to = first[side], first[(side + 1) % 3]
        return @fixed[from] = @fixed[to] = true if second[other] == from

        fence(first, from, to, 1.0) unless same?(first[side + 3], second[(other + 1) % 3 + 3]) && same?(first[(side + 1) % 3 + 3], second[other + 3])
      end

      # Two corners look the same on both sides of an edge.
      def same?(first, second)
        first == second || (@owners[first] == @owners[second] && @uvs[first] == @uvs[second] && @colors[first] == @colors[second])
      end

      def fence(face, from, to, weight)
        x, y, z = normal(face[0], face[1], face[2])
        ex, ey, ez = @xs[to] - @xs[from], @ys[to] - @ys[from], @zs[to] - @zs[from]
        x, y, z = ey * z - ez * y, ez * x - ex * z, ex * y - ey * x
        length = Math.sqrt(x * x + y * y + z * z)
        return if length.zero?

        [from, to].each { |point| plane(point, from, x / length, y / length, z / length, (ex * ex + ey * ey + ez * ez) * weight) }
      end

      def plane(point, through, x, y, z, weight)
        d = -(x * @xs[through] + y * @ys[through] + z * @zs[through])
        start = point * 10
        q = @quadrics
        q[start] += x * x * weight
        q[start + 1] += x * y * weight
        q[start + 2] += x * z * weight
        q[start + 3] += x * d * weight
        q[start + 4] += y * y * weight
        q[start + 5] += y * z * weight
        q[start + 6] += y * d * weight
        q[start + 7] += z * z * weight
        q[start + 8] += z * d * weight
        q[start + 9] += d * d * weight
      end

      def normal(a, b, c)
        ax, ay, az = @xs[a], @ys[a], @zs[a]
        bx, by, bz = @xs[b] - ax, @ys[b] - ay, @zs[b] - az
        cx, cy, cz = @xs[c] - ax, @ys[c] - ay, @zs[c] - az
        [by * cz - bz * cy, bz * cx - bx * cz, bx * cy - by * cx]
      end

      def neighbors(point)
        after = @around[point].map { |index| next_to(@faces[index], point, 1) }
        # Inside of a surface, each neighbor is the next point of one face.
        return after unless @border[point] || @fixed[point]

        after | @around[point].map { |index| next_to(@faces[index], point, 2) }
      end

      def next_to(face, point, steps) = face[(face.index(point) + steps) % 3]

      # Returns each point that can move with the cost of its best move, the cheapest first.
      def cheapest
        candidates = []
        @around.each_with_index do |faces, point|
          next if faces.empty? || @fixed[point]

          best = Float::INFINITY
          open = @border[point]
          faces.each do |index|
            face = @faces[index]
            price = cost(point, next_to(face, point, 1))
            best = price if price < best
            # Inside of a surface, it is also the next point of another face.
            next unless open

            price = cost(point, next_to(face, point, 2))
            best = price if price < best
          end
          candidates << [best, point]
        end
        candidates.sort
      end

      def cost(point, goal)
        x, y, z = @xs[goal], @ys[goal], @zs[goal]
        total = error(point * 10, x, y, z) + error(goal * 10, x, y, z)
        x -= @xs[point]
        y -= @ys[point]
        z -= @zs[point]
        change = (x * x + y * y + z * z) * LENGTH
        if (tint = @tints[point]) && (other = @tints[goal])
          change += ((tint[0] - other[0])**2 + (tint[1] - other[1])**2 + (tint[2] - other[2])**2) * COLOR * COLOR
        end
        total + change * @areas[point]
      end

      def error(start, x, y, z)
        q = @quadrics
        sum = x * (q[start] * x + 2 * (q[start + 1] * y + q[start + 2] * z + q[start + 3])) +
              y * (q[start + 4] * y + 2 * (q[start + 5] * z + q[start + 6])) + z * (q[start + 7] * z + 2 * q[start + 8]) + q[start + 9]
        # Rounding can make the error of a flat surface negative.
        sum.negative? ? 0.0 : sum
      end

      # Moves a point onto its neighbor, unless that would tear, fold, or smear the surface.
      def collapse(point, goal)
        shared, rest = @around[point].partition { |index| @faces[index].index(goal)&.<(3) }
        return false unless shared.length == (@border[point] ? 1 : 2)
        return false unless (neighbors(point) & neighbors(goal)).length == shared.length

        corners = {}
        shared.each do |index|
          face = @faces[index]
          from, to = face[face.index(point) + 3], face[face.index(goal) + 3]
          # Where a cut in the texture ends, one corner would have to move to two places.
          return false unless same?(corners.fetch(from, to), to)

          corners[from] = to
        end
        moves = rest.map do |index|
          face = @faces[index]
          side = face.index(point)
          a, b = face[(side + 1) % 3], face[(side + 2) % 3]
          return false if folds?(point, goal, a, b)
          # The last point above a triangle would leave two triangles back to back.
          return false if rest.length == 1 && @around[goal].any? { |other| (@faces[other].first(3) & [a, b]).length == 2 && !shared.include?(other) }

          corner = corners[face[side + 3]] || nearest(face[side + 3], corners)
          return false unless corner

          [index, side, corner]
        end
        moves.each do |index, side, corner|
          face = @faces[index].dup
          face[side] = goal
          face[side + 3] = corner
          @faces[index] = face
        end
        shared.each do |index|
          @faces[index].first(3).each { |other| @around[other].delete(index) }
          @faces[index] = nil
        end
        @around[goal].concat(rest)
        @around[point] = []
        @count -= shared.length
        10.times { |index| @quadrics[goal * 10 + index] += @quadrics[point * 10 + index] }
        @areas[goal] += @areas[point]
        true
      end

      def folds?(point, goal, a, b)
        x, y, z = normal(point, a, b)
        nx, ny, nz = normal(goal, a, b)
        x * nx + y * ny + z * nz <= 0.1 * Math.sqrt((x * x + y * y + z * z) * (nx * nx + ny * ny + nz * nz))
      end

      # On hard edges, corners differ only in their normal. Between two parts of a texture, there is no such corner.
      def nearest(corner, corners)
        normal = @normals[corner]
        fitting = corners.select { |from, _to| same?(from, corner) }
        fitting.max_by { |from, _to| normal ? normal.dot(@normals[from]) : 0 }&.last
      end
    end
    private_constant :Surface
  end
  private_constant :Simplifier
end
