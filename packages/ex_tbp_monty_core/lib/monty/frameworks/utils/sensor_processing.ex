defmodule Monty.Frameworks.Utils.SensorProcessing do
  @moduledoc """
  What a sensor module makes of a depth image.

  Mirrors `tbp/monty/frameworks/utils/sensor_processing.py`, which is a file of
  functions rather than classes — the curvature estimation, the patch
  normalisation, the surface normalisation. What is ported so far:

    * `log_sign/1` — **ported**: a signed logarithm, which is how a curvature
      becomes a feature a learning module can average;
    * `pixel_dist_to_center/3`, `weight_matrix/3`, `center_neighbors/3` —
      **ported**: which pixels of a patch take part in a fit, and how much;
    * `surface_normal_total_least_squares/4` — **ported**: the plane through
      those pixels, whose least-spread direction is the surface normal;
    * `principal_curvatures/4` — **ported**: the quadric fitted to the same
      pixels, whose shape operator answers the two principal curvatures and
      their directions.

    * `arc_from_projection/3`, `directional_curvature/5`,
      `arc_length_corrected_displacement/6`, `unit_vector?/2` and
      `coplanar?/4` — **ported**: how far along a curved surface a movement
      really went, which is what a 2-D model is built from.

  Not ported: `surface_normal_naive/2` and
  `surface_normal_ordinary_least_squares/4` (Monty defaults to total least
  squares), and `surface_normal_sliding_window/…`.

  And one function that file does not have but its module uses:

    * `rgb2hsv/1` — reproduced from `skimage.color.rgb2hsv`, which is what
      `CameraSM` calls to turn the centre pixel into Monty's `hsv` feature. It
      is here rather than in the simulator because a simulator that invented its
      own hue would train a learning module on a different feature from Monty's.

  The two estimators take a point cloud in the shape the depth-to-points
  transform leaves it: one row per pixel, `[x, y, z, on_surface]`, in Monty's
  order — so `center_id` is a row index and a patch's width is the square root of
  its row count. `Monty.Simulators.Synthetic.SensorModule` still reads the
  geometry a world reports rather than calling these; wiring them in is a step of
  its own.
  """

  @doc """
  A signed logarithm: `sign(x) * ln(|x| + 1)`.

  Monty's `log_sign`, which scales a curvature without losing which way the
  surface bends — a convex surface has negative principal curvatures, and a
  plain logarithm would lose that. The `+ 1` keeps values near zero from
  running off to negative infinity.

      iex> Monty.Frameworks.Utils.SensorProcessing.log_sign(0.0)
      0.0

      iex> Monty.Frameworks.Utils.SensorProcessing.log_sign(-1.0)
      -0.6931471805599453
  """
  alias ExTbpMonty.Core.MatcherNif

  alias Monty.Frameworks.Utils.SpatialArithmetics
  alias Monty.Geometry.LinearAlgebra
  alias Monty.Geometry.Rotation

  # How wide a neighbourhood each fit uses, as a fraction of the patch: Monty's
  # own defaults, 3.2 for the plane and 2.13 for the quadric.
  @neighbor_patch_frac 3.2
  @curvature_patch_frac 2.13

  @spec log_sign(number() | [number()]) :: float() | [float()]
  def log_sign(value) when is_number(value) do
    sign = if value < 0, do: -1.0, else: 1.0
    sign * :math.log(abs(value) + 1.0)
  end

  def log_sign(values) when is_list(values), do: Enum.map(values, &log_sign/1)

  # Monty's `FLAT_THRESHOLD`: below this product of curvature and projection, the
  # arc and the chord differ by less than the noise in either.
  @flat_threshold 0.001

  @doc "Monty's `FLAT_THRESHOLD`, for a caller that wants to pass its own."
  @spec flat_threshold() :: float()
  def flat_threshold, do: @flat_threshold

  @doc """
  The true distance along a curved surface, from its straight-line projection.

  A sensor that moves along a surface measures a chord in the tangent plane, and
  a chord is shorter than the arc it subtends. On a circle of curvature `k`,
  `projection = sin(k · arc) / k`, so the arc is `asin(k · projection) / k` —
  Monty's `arc_from_projection`.

  Two guards, both about not believing the circle where it cannot apply: a
  product below `threshold` is flat enough that the correction is noise, and one
  at or above 1 says the step reached the far side of the circle, which is not a
  circle any more. Both return the projection unchanged.

      iex> Monty.Frameworks.Utils.SensorProcessing.arc_from_projection(0.5, 1.0)
      0.5235987755982989
  """
  @spec arc_from_projection(number(), number(), number()) :: float()
  def arc_from_projection(tangent_projection, curvature, threshold \\ @flat_threshold) do
    projection = tangent_projection * 1.0
    product = abs(curvature) * abs(projection)

    cond do
      product < threshold -> projection
      product >= 1.0 -> projection
      true -> :math.asin(product) / abs(curvature) * sign_of(projection)
    end
  end

  # numpy's `copysign`, which is what makes the sign of the angle follow the
  # projection rather than the curvature — a concave surface moves backwards.
  defp sign_of(value) when value < 0, do: -1.0
  defp sign_of(_value), do: 1.0

  @doc "Whether a vector has unit length, to `tolerance` — Monty's `is_unit_vector`."
  @spec unit_vector?([number()], float()) :: boolean()
  def unit_vector?(vector, tolerance \\ 1.0e-6),
    do: abs(SpatialArithmetics.magnitude(vector) - 1.0) <= tolerance

  @doc """
  Whether a vector lies in the plane two others span.

  `|v · (b1 × b2)|` against `tolerance`: a direction with any component out of
  the plane has a curvature that the two principal curvatures do not describe.
  """
  @spec coplanar?([number()], [number()], [number()], float()) :: boolean()
  def coplanar?(basis_1, basis_2, vector, tolerance \\ 1.0e-6) do
    plane_normal = SpatialArithmetics.cross(basis_1, basis_2)
    out_of_plane = abs(SpatialArithmetics.dot(vector, plane_normal))
    out_of_plane <= tolerance
  end

  @doc """
  The normal curvature in one direction, from the two principal curvatures.

  Euler's formula, `k(θ) = k₁cos²θ + k₂sin²θ`, where `θ` is the angle between the
  direction and the first principal direction. It holds only for the *principal*
  directions, which is why the two guards exist: directions that are not unit
  vectors, or a movement that is not in their plane, have no answer here and are
  refused rather than approximated.

  A movement of zero length has no direction, so it curves by nothing.
  """
  @spec directional_curvature([number()], float(), float(), [number()], [number()]) :: float()
  def directional_curvature(movement_direction, k1, k2, pc1_dir, pc2_dir) do
    unless unit_vector?(pc1_dir) and unit_vector?(pc2_dir) do
      raise ArgumentError, "The pc1_dir and pc2_dir must be unit vectors."
    end

    if SpatialArithmetics.magnitude(movement_direction) <= 1.0e-6 do
      0.0
    else
      move_hat = SpatialArithmetics.normalize(movement_direction)

      unless coplanar?(pc1_dir, pc2_dir, move_hat) do
        raise ArgumentError,
              "The movement_direction must lie in the plane of pc1_dir and pc2_dir."
      end

      cos_theta_squared = SpatialArithmetics.dot(move_hat, pc1_dir) ** 2
      k1 * cos_theta_squared + k2 * (1.0 - cos_theta_squared)
    end
  end

  @doc """
  A 2-D movement on a curved surface, corrected along each basis direction.

  Monty's `arc_length_corrected_displacement`: `{du, dv}` is what a flat surface
  would have measured, and the answer is how far the sensor really travelled
  along each direction, given the curvature in that direction. A 2-D model built
  from the chords instead would shrink every step on a curved patch.
  """
  @spec arc_length_corrected_displacement(
          float(),
          float(),
          [number()],
          [number()],
          [number()],
          Monty.Geometry.SurfacePoseVectors.t()
        ) :: {float(), float()}
  def arc_length_corrected_displacement(
        du,
        dv,
        basis_u,
        basis_v,
        principal_curvatures,
        curvature_pose_vectors
      ) do
    [k1, k2] = principal_curvatures
    pc1_dir = Monty.Geometry.SurfacePoseVectors.principal_curvature_1(curvature_pose_vectors)
    pc2_dir = Monty.Geometry.SurfacePoseVectors.principal_curvature_2(curvature_pose_vectors)

    {
      arc_from_projection(du, directional_curvature(basis_u, k1, k2, pc1_dir, pc2_dir)),
      arc_from_projection(dv, directional_curvature(basis_v, k1, k2, pc1_dir, pc2_dir))
    }
  end

  @doc """
  Point pair features: the four numbers that describe how two surface points sit
  relative to each other — Monty's `point_pair_features`.

  The line between them, its length, and the three angles it makes with the two
  surface normals and they with each other: `[length, angle(n_i, line),
  angle(n_j, line), angle(n_i, n_j)]`, in radians, with the line taken from `i`
  to `j`.

  A displacement module keeps these on every edge of a graph, so a step's
  displacement can be compared with a stored one however the object is turned.

      iex> Monty.Frameworks.Utils.SensorProcessing.point_pair_features(
      ...>   [0.0, 0.0, 0.0],
      ...>   [1.0, 0.0, 0.0],
      ...>   [1.0, 0.0, 0.0],
      ...>   [0.0, 1.0, 0.0]
      ...> )
      [1.0, 0.0, 1.5707963267948966, 1.5707963267948966]
  """
  @spec point_pair_features([number()], [number()], [number()], [number()]) :: [float()]
  def point_pair_features(pos_i, pos_j, normal_i, normal_j) do
    line = SpatialArithmetics.subtract(pos_j, pos_i)

    [
      SpatialArithmetics.magnitude(line),
      SpatialArithmetics.get_angle_between(normal_i, line),
      SpatialArithmetics.get_angle_between(normal_j, line),
      SpatialArithmetics.get_angle_between(normal_i, normal_j)
    ]
  end

  @doc """
  One `rgb` pixel as hue, saturation and value, each in `0..1`.

  `skimage.color.rgb2hsv`, whose conventions this follows: hue is the angle
  round the colour wheel divided by 360, so red is 0, green a third and blue two
  thirds; saturation is how far the colour is from grey; value is the brightest
  channel. A grey pixel has no hue to speak of and skimage answers 0 for it, as
  this does.

  What it also follows is `img_as_float`, which skimage applies before any of
  that: a pixel whose channels are integers is a `uint8` image and means
  `n / 255`, while a pixel of floats is already in `0..1`. Monty's `CameraSM`
  hands `rgb2hsv` a camera image, so this is the branch that is used in a run —
  and skipping it leaves the value channel on a 0..255 scale while hue and
  saturation are already unit-scaled, which is a percept no learning module can
  score against the graph it has.

      iex> Monty.Frameworks.Utils.SensorProcessing.rgb2hsv([1.0, 0.0, 0.0])
      [0.0, 1.0, 1.0]

      iex> Monty.Frameworks.Utils.SensorProcessing.rgb2hsv([255, 0, 0])
      [0.0, 1.0, 1.0]
  """
  @spec rgb2hsv([number()]) :: [float()]
  def rgb2hsv([red, green, blue]) do
    [red, green, blue] = as_unit([red, green, blue])

    brightest = max(red, max(green, blue))
    darkest = min(red, min(green, blue))
    delta = brightest - darkest

    [hue(red, green, blue, brightest, delta), saturation(brightest, delta), brightest]
  end

  # skimage's `img_as_float` scales a byte by the *reciprocal* of 255, and
  # `x * (1/255)` is not `x / 255` in the last bit: on a byte of 148 the two
  # answers are adjacent doubles, and a percept compared with Monty's has to
  # have his (`scripts/probe_percept_parity.exs`).
  @unit_step 1.0 / 255.0

  # skimage's `img_as_float`: integers are byte samples of a camera image.
  defp as_unit([red, green, blue])
       when is_integer(red) and is_integer(green) and is_integer(blue),
       do: [red * @unit_step, green * @unit_step, blue * @unit_step]

  defp as_unit(pixel), do: pixel

  defp saturation(brightest, _delta) when brightest == 0.0, do: 0.0

  defp saturation(brightest, delta), do: delta / brightest

  # No spread between the channels means no hue: the pixel is grey.
  defp hue(_red, _green, _blue, _brightest, delta) when delta == 0.0, do: 0.0

  defp hue(red, green, blue, brightest, delta) do
    degrees =
      cond do
        brightest == red -> 60.0 * (green - blue) / delta
        brightest == green -> 60.0 * ((blue - red) / delta + 2.0)
        true -> 60.0 * ((red - green) / delta + 4.0)
      end

    # A red-dominant pixel can come out negative: the wheel wraps at red.
    wrap(degrees / 360.0)
  end

  defp wrap(hue) when hue < 0.0, do: wrap(hue + 1.0)
  defp wrap(hue) when hue >= 1.0, do: wrap(hue - 1.0)
  defp wrap(hue), do: hue

  @doc """
  The surface normal at the middle of a patch, and whether it is worth having.

  Total least squares: the plane the neighbourhood's points lie in least badly,
  whose normal direction is the one with the least spread. The viewing direction
  only decides which way along that line the answer points — Monty aligns it
  with the camera, so a normal always faces the sensor that saw it.

  Options: `:neighbor_patch_frac`, how wide the neighbourhood is as a fraction
  of the patch's width.

  Answers `{[0.0, 0.0, 1.0], false}` when the middle pixel is not on the object,
  or when the neighbourhood is too small or too degenerate to fit.
  """
  @spec surface_normal_total_least_squares(
          [[float()]],
          non_neg_integer(),
          [float()],
          keyword()
        ) :: {[float()], boolean()}
  def surface_normal_total_least_squares(point_cloud, center_id, view_direction, options \\ []) do
    neighbors =
      center_neighbors(
        point_cloud,
        center_id,
        Keyword.get(options, :neighbor_patch_frac, @neighbor_patch_frac)
      )

    with true <- on_object?(point_cloud, center_id),
         [_, _, _ | _rest] <- neighbors,
         {normal, true} <- plane_normal(neighbors) do
      {align_with_view(normal, view_direction), true}
    else
      _not_defined -> {[0.0, 0.0, 1.0], false}
    end
  end

  # The least-spread direction of the neighbourhood.
  #
  # Monty's scatter matrix is reproduced as it stands: `p_mean` is the mean
  # divided by the count a second time, so the mean's outer product is
  # under-subtracted and the matrix is inflated along the neighbourhood's own
  # offset (`docs/monty-differences.md` §1.9). The points are already relative to the
  # middle pixel, so that offset is small and the estimate is barely moved; a
  # one-sided neighbourhood is where the difference shows.
  #
  # One walk, not nine. Every cell of `Xᵀ X` used to be its own pass over the
  # neighbourhood, and each of those passes reached into a point by index — a
  # walk of the row to pick a coordinate out of it, twice per point per cell. All
  # nine sums are accumulated here together, in the points' own order, so each one
  # adds the same numbers in the same order as its own walk did and the answer is
  # unchanged.
  defp plane_normal(points) do
    count = length(points)

    {xx, xy, xz, yy, yz, zz, sum_x, sum_y, sum_z} =
      Enum.reduce(points, {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0}, fn
        [x, y, z | _rest], {xx, xy, xz, yy, yz, zz, sum_x, sum_y, sum_z} ->
          {xx + x * x, xy + x * y, xz + x * z, yy + y * y, yz + y * z, zz + z * z, sum_x + x,
           sum_y + y, sum_z + z}
      end)

    offset_x = sum_x / count / count
    offset_y = sum_y / count / count
    offset_z = sum_z / count / count

    # `1/n · Xᵀ X − p_mean · p_meanᵀ`, with the six distinct products.
    scatter = [
      [
        xx / count - offset_x * offset_x,
        xy / count - offset_x * offset_y,
        xz / count - offset_x * offset_z
      ],
      [
        xy / count - offset_y * offset_x,
        yy / count - offset_y * offset_y,
        yz / count - offset_y * offset_z
      ],
      [
        xz / count - offset_z * offset_x,
        yz / count - offset_z * offset_y,
        zz / count - offset_z * offset_z
      ]
    ]

    case LinearAlgebra.symmetric_eigen(scatter) do
      [{_value, normal} | _rest] -> {normal, true}
      [] -> {[0.0, 0.0, 1.0], false}
    end
  end

  defp align_with_view(normal, view_direction) do
    if SpatialArithmetics.dot(view_direction, normal) < 0.0,
      do: SpatialArithmetics.scale(normal, -1.0),
      else: normal
  end

  @doc """
  The two principal curvatures at the middle of a patch, and their directions.

  A quadric is fitted to the patch's points in the frame of the surface normal —
  `n = a u² + b v² + c u v + d u + e v + f` — and the shape operator that falls
  out of it answers the curvatures. Negative means convex, as Monty's are, and
  the largest is answered first.

  Options: `:neighbor_patch_frac` (the width of the Gaussian that weights the
  fit), `:weighted` and `:fit_intercept`, as Monty's own are.

  Answers `{k1, k2, dir1, dir2, valid?}`: zeros and zero vectors when the middle
  pixel is not on the object or the fit has too little to work with.
  """
  @spec principal_curvatures([[float()]], non_neg_integer(), [float()], keyword()) ::
          {float(), float(), [float()], [float()], boolean()}
  def principal_curvatures(point_cloud, center_id, normal, options \\ []) do
    curvatures =
      case native_curvatures(point_cloud, center_id, normal, options) do
        {:ok, curvatures} -> curvatures
        :read_the_reference -> reference_curvatures(point_cloud, center_id, normal, options)
      end

    numpy_eigenvector_sign(curvatures)
  end

  # The sign numpy's `eig` answers with, which is the sign Monty's directions
  # carry — and the kernel's is the opposite one.
  #
  # `np.linalg.eig` hands Monty a pair of eigenvectors, and a pair and its
  # negation describe the same surface: only the sign of the product
  # `(dir1, dir2, normal)` is fixed, and Monty fixes it himself by flipping
  # `dir2` when the triple is left-handed. The *remaining* sign is numpy's, and
  # a port has to have it too, because a surface policy steers by `dir1`: two
  # ports with opposite signs walk round an object in opposite directions, read a
  # different number of percepts and pay different amounts for the same episode
  # (`scripts/probe_action_stream.exs`, and Monty's own recording settles it —
  # see `test/monty/frameworks/utils/principal_direction_sign_test.exs`).
  defp numpy_eigenvector_sign({k1, k2, dir1, dir2, true}) do
    {k1, k2, negate(dir1), negate(dir2), true}
  end

  defp numpy_eigenvector_sign(curvatures), do: curvatures

  defp negate([x, y, z]), do: [-x, -y, -z]

  # The same fit, one native call for the whole patch.
  #
  # The patch is four numbers a pixel — where it is and whether it is on the
  # object — and the answer is the two curvatures and their directions. What a
  # step pays in Elixir for this is a list per point and a list per row of the
  # design matrix; what it pays here is the bytes it was read from.
  defp native_curvatures(point_cloud, center_id, normal, options) do
    with true <- MatcherNif.loaded?(),
         {points, stride} when is_binary(points) <- cloud_bytes(point_cloud) do
      width = patch_width(length(point_cloud))

      answer =
        MatcherNif.principal_curvatures(
          points,
          stride,
          width,
          center_id,
          params_bytes(normal),
          params_bytes([
            Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac),
            if(Keyword.get(options, :weighted, true), do: 1.0, else: 0.0),
            if(Keyword.get(options, :fit_intercept, true), do: 1.0, else: 0.0)
          ])
        )

      {:ok, read_curvatures(answer)}
    else
      _read_the_reference -> :read_the_reference
    end
  end

  defp reference_curvatures(point_cloud, center_id, normal, options) do
    if on_object?(point_cloud, center_id) do
      case curvature_fit(point_cloud, center_id, normal, options) do
        {:ok, k1, k2, direction_1, direction_2} -> {k1, k2, direction_1, direction_2, true}
        :not_defined -> undefined_curvatures()
      end
    else
      undefined_curvatures()
    end
  end

  # The patch as the bytes a kernel reads, or `nil` when its rows are not all the
  # same length — a kernel reads one row after another, and rows of different
  # widths would have it read one pixel's numbers as another's.
  defp cloud_bytes([]), do: nil

  defp cloud_bytes([first | _rest] = point_cloud) do
    stride = length(first)

    if Enum.all?(point_cloud, &(length(&1) == stride)) do
      {encode_cloud(point_cloud, stride), stride}
    else
      nil
    end
  end

  # A pixel row is four numbers, and matching them in the row keeps one binary
  # per row: the nested comprehension this replaces built a binary a value at a
  # time and measured five times the reductions and twice the wall time of one
  # 64×64 patch. A row of another width still takes the general encoder.
  defp encode_cloud(point_cloud, 4) do
    for [x, y, z, mask] <- point_cloud, into: <<>> do
      <<x * 1.0::float-64-little, y * 1.0::float-64-little, z * 1.0::float-64-little,
        mask * 1.0::float-64-little>>
    end
  end

  defp encode_cloud(point_cloud, _stride) do
    for row <- point_cloud, value <- row, into: <<>>, do: <<value * 1.0::float-64-little>>
  end

  defp params_bytes(values) do
    for value <- values, into: <<>>, do: <<value * 1.0::float-64-little>>
  end

  defp read_curvatures(
         <<k1::float-64-little, k2::float-64-little, d1x::float-64-little, d1y::float-64-little,
           d1z::float-64-little, d2x::float-64-little, d2y::float-64-little, d2z::float-64-little,
           valid::float-64-little>>
       ) do
    {k1, k2, [d1x, d1y, d1z], [d2x, d2y, d2z], valid != 0.0}
  end

  defp undefined_curvatures, do: {0.0, 0.0, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], false}

  @doc """
  A value clipped into a range and square-rooted, keeping its sign.

  `scale_clip`, which brings a Gaussian or mean curvature into a range a learning
  module can use and softens the outliers: the square root of anything clipped to
  `[-clip, clip]`, signed as the input was.
  """
  @spec scale_clip(number(), number()) :: float()
  def scale_clip(value, clip) do
    clipped = value |> max(-clip) |> min(clip)
    sign(clipped) * :math.sqrt(abs(clipped))
  end

  defp sign(value) when value < 0.0, do: -1.0
  defp sign(value) when value > 0.0, do: 1.0
  defp sign(_zero), do: 0.0

  @doc """
  Every pixel's distance from the middle of the patch, in pixels.

  The patch is square, and its rows are one pixel each, so the width is the
  square root of the row count — Monty's own assumption. Distances are what a
  neighbourhood and a weight are decided by.
  """
  @spec pixel_dist_to_center(pos_integer(), pos_integer(), non_neg_integer()) :: [float()]
  def pixel_dist_to_center(n_points, patch_width, center_id) do
    center_row = div(center_id, patch_width)
    center_column = rem(center_id, patch_width)

    for index <- 0..(n_points - 1) do
      row = div(index, patch_width)
      column = rem(index, patch_width)

      :math.sqrt(
        (row - center_row) * (row - center_row) +
          (column - center_column) * (column - center_column)
      )
    end
  end

  @doc """
  A Gaussian weight per pixel of the patch, summing to one.

  The fit is a local one: a pixel `neighbor_patch_frac`-th of the patch away
  from the middle counts `e^-2` as much as the pixel at the middle, so the
  quadric follows the surface near the point the sensor is reporting rather than
  the whole patch.
  """
  @spec weight_matrix(pos_integer(), non_neg_integer(), keyword()) :: [float()]
  def weight_matrix(n_points, center_id, options \\ []) do
    patch_width = patch_width(n_points)
    sigma = patch_width / Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac)
    normaliser = :math.sqrt(2.0 * :math.pi()) * sigma

    weights =
      Enum.map(pixel_dist_to_center(n_points, patch_width, center_id), fn distance ->
        1.0 / normaliser * :math.exp(-distance * distance / (2.0 * sigma * sigma))
      end)

    total = Enum.sum(weights)
    Enum.map(weights, &(&1 / total))
  end

  @doc """
  The points of the patch within a neighbourhood of its middle, as coordinates.

  They are answered relative to the middle pixel, and only the ones on the
  object: a normal fitted across points that are not on it is a normal of
  nothing. `neighbor_patch_frac` is how wide the neighbourhood is, as a fraction
  of the patch's width.
  """
  @spec center_neighbors([[float()]], non_neg_integer(), float()) :: [Rotation.vector()]
  def center_neighbors(point_cloud, center_id, neighbor_patch_frac) do
    [center_x, center_y, center_z | _rest] = Enum.at(point_cloud, center_id)
    n_points = length(point_cloud)
    width = patch_width(n_points)
    radius = width / neighbor_patch_frac
    center_row = div(center_id, width)
    center_column = rem(center_id, width)

    point_cloud
    |> neighbors(
      0,
      0,
      width,
      center_row,
      center_column,
      radius,
      {center_x, center_y, center_z},
      []
    )
    |> Enum.reverse()
  end

  # One walk keeps the neighbour and its distance together: zipping every
  # pixel with a distance list and filtering a tuple per pixel spent most of its
  # reductions on the lists, and the walk answers the same points in the same
  # order with the same distance arithmetic.
  defp neighbors([], _row, _column, _width, _center_row, _center_column, _radius, _center, acc),
    do: acc

  defp neighbors(
         [pixel | pixels],
         row,
         column,
         width,
         center_row,
         center_column,
         radius,
         center,
         acc
       ) do
    distance =
      :math.sqrt(
        (row - center_row) * (row - center_row) +
          (column - center_column) * (column - center_column)
      )

    acc =
      if distance <= radius and on_surface?(pixel) do
        [x, y, z | _rest] = pixel
        {center_x, center_y, center_z} = center
        [[x - center_x, y - center_y, z - center_z] | acc]
      else
        acc
      end

    {next_row, next_column} = next_position(row, column, width)

    neighbors(
      pixels,
      next_row,
      next_column,
      width,
      center_row,
      center_column,
      radius,
      center,
      acc
    )
  end

  defp next_position(row, column, width) when column + 1 == width, do: {row + 1, 0}
  defp next_position(row, column, _width), do: {row, column + 1}

  # A row is a pixel's place and whether it is on the object: the mask is its
  # last number, and a patch's rows are four numbers, so it is matched rather
  # than found.
  defp on_surface?([_x, _y, _z, mask | _rest]), do: mask > 0.0
  defp on_surface?(row), do: List.last(row) > 0.0

  defp patch_width(n_points), do: n_points |> :math.sqrt() |> round()

  # Whether the middle pixel of the patch is on the object, which is Monty's
  # precondition for estimating anything about the surface there.
  defp on_object?(point_cloud, center_id) do
    List.last(Enum.at(point_cloud, center_id)) > 0.0
  end

  defp curvature_fit(point_cloud, center_id, normal, options) do
    center = Enum.at(point_cloud, center_id)
    [center_x, center_y, center_z | _rest] = center

    relative =
      Enum.map(point_cloud, fn [x, y, z, mask | tail] ->
        [x - center_x, y - center_y, z - center_z, mask | tail]
      end)

    on_object = Enum.filter(relative, fn row -> List.last(row) > 0.0 end)
    points = Enum.map(on_object, &Enum.take(&1, 3))

    {u_direction, v_direction} = tangent_frame(normal)
    u = Enum.map(points, &SpatialArithmetics.dot(&1, u_direction))
    v = Enum.map(points, &SpatialArithmetics.dot(&1, v_direction))
    heights = Enum.map(points, &SpatialArithmetics.dot(&1, normal))

    design = design_matrix(u, v, Keyword.get(options, :fit_intercept, true))
    weights = fit_weights(point_cloud, center_id, options)

    with {:ok, params} <- fit(design, weights, heights),
         {:ok, k1, k2, first, second} <- curvatures(params) do
      direction_1 = combine(first, u_direction, v_direction)
      direction_2 = combine(second, u_direction, v_direction)
      {:ok, k1, k2, direction_1, right_hand_partner(direction_1, direction_2, normal)}
    else
      _not_defined -> :not_defined
    end
  end

  # Two directions square to the normal. Monty picks the x axis crossed with the
  # normal, unless the normal is along z, in which case it takes z itself.
  defp tangent_frame(normal) do
    [normal_x, _normal_y, normal_z] = normal

    u_direction =
      if normal_z != 0.0,
        do: SpatialArithmetics.normalize([1.0, 0.0, -normal_x / normal_z]),
        else: [0.0, 0.0, 1.0]

    v_direction = SpatialArithmetics.cross(normal, u_direction) |> SpatialArithmetics.normalize()
    {u_direction, v_direction}
  end

  defp combine([across, down], u_direction, v_direction) do
    SpatialArithmetics.add(
      SpatialArithmetics.scale(u_direction, across),
      SpatialArithmetics.scale(v_direction, down)
    )
    |> SpatialArithmetics.normalize()
  end

  # Monty always has the second direction to the right of the first about the
  # normal, so the pair is a right-handed frame.
  defp right_hand_partner(direction_1, direction_2, normal) do
    if SpatialArithmetics.get_right_hand_angle(direction_1, direction_2, normal) < 0.0,
      do: SpatialArithmetics.scale(direction_2, -1.0),
      else: direction_2
  end

  defp design_matrix(u, v, fit_intercept?) do
    Enum.zip_with([u, v], fn [across, down] ->
      basis = [across * across, down * down, across * down, across, down]
      if fit_intercept?, do: basis ++ [1.0], else: basis
    end)
  end

  # A Gaussian weight per pixel, by how far it is from the middle of the patch:
  # what makes the fit a local one. Monty builds the weights for the whole patch
  # and keeps the ones on the object; so does this.
  defp fit_weights(point_cloud, center_id, options) do
    if Keyword.get(options, :weighted, true) do
      full =
        weight_matrix(length(point_cloud), center_id,
          neighbor_patch_frac: Keyword.get(options, :neighbor_patch_frac, @curvature_patch_frac)
        )

      point_cloud
      |> Enum.map(fn row -> List.last(row) > 0.0 end)
      |> Enum.zip(full)
      |> Enum.filter(fn {on_object?, _weight} -> on_object? end)
      |> Enum.map(fn {_on_object?, weight} -> weight end)
    else
      :all
    end
  end

  # The weighted least-squares fit: `A = Xᵀ W X` and `b = Xᵀ W n`, solved.
  #
  # Monty asks whether `A` can be inverted at all — by its condition number —
  # before solving. Here a system that cannot be solved answers `:singular`,
  # which is the same decision for the case that happens: a patch with too few
  # pixels on the object to fit six parameters.
  defp fit(design, weights, heights) do
    transposed = transpose(design)

    a_matrix = multiply(transposed, scale_rows(design, weights))
    b = Enum.map(transposed, &inner(&1, scale_values(heights, weights)))

    LinearAlgebra.solve(a_matrix, b)
  end

  defp scale_rows(rows, :all), do: rows

  defp scale_rows(rows, weights) do
    Enum.zip_with([rows, weights], fn [row, weight] -> Enum.map(row, &(&1 * weight)) end)
  end

  defp scale_values(values, :all), do: values

  defp scale_values(values, weights) do
    Enum.zip_with([values, weights], fn [value, weight] -> value * weight end)
  end

  # `guv` and `buv`, the first and second fundamental forms of the fitted
  # quadric, and the shape operator `guv⁻¹ buv` between them. Its eigenvalues are
  # the principal curvatures, and its eigenvectors their directions in the `(u,
  # v)` frame.
  defp curvatures([a, b, c, d, e | _rest]) do
    guv = [[1.0 + d * d, d * e], [d * e, 1.0 + e * e]]
    buv = [[2.0 * a, c], [c, 2.0 * b]]

    with {:ok, first} <- LinearAlgebra.solve(guv, column(buv, 0)),
         {:ok, second} <- LinearAlgebra.solve(guv, column(buv, 1)) do
      [{k1, direction_1}, {k2, direction_2}] = LinearAlgebra.eigen_2x2(rows_of([first, second]))
      {:ok, k1, k2, direction_1, direction_2}
    end
  end

  defp column(matrix, index), do: Enum.map(matrix, &Enum.at(&1, index))

  defp rows_of([first, second]), do: Enum.zip_with([first, second], & &1)

  defp multiply(left, right) do
    columns = transpose(right)
    Enum.map(left, fn row -> Enum.map(columns, &inner(row, &1)) end)
  end

  # A dot product of any length: the fit's rows are five or six numbers, not
  # three, so `SpatialArithmetics.dot/2` does not reach.
  defp inner(left, right), do: Enum.zip_with([left, right], fn [a, b] -> a * b end) |> Enum.sum()

  defp transpose(matrix), do: Enum.zip_with(matrix, & &1)
end
