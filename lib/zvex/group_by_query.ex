defmodule Zvex.GroupByQuery do
  @moduledoc """
  Fluent builder for vector search grouped by a scalar field.

  A group-by query runs one similarity search and buckets the hits by the
  value of a scalar field, returning up to `per_group` results for each of
  up to `groups` groups.

  ## Example

      alias Zvex.GroupByQuery

      vec = Zvex.Vector.from_list([0.1, 0.2, 0.3, 0.4], :fp32)

      GroupByQuery.new("embedding", vec, by: "category")
      |> GroupByQuery.groups(5)
      |> GroupByQuery.per_group(3)
      |> GroupByQuery.filter("year > 2020")
      |> GroupByQuery.output_fields(["title"])
      |> GroupByQuery.hnsw(ef: 100)
      |> GroupByQuery.execute(collection)
      # {:ok, [%Zvex.GroupByQuery.Group{value: "science", results: [%Zvex.Query.Result{...}]}]}

  ## Behavior

  - Defaults to 2 groups and 3 results per group.
  - `output_fields` `[]` (the default) returns all scalar fields.
  - Groups are ordered by their best result's score, and results within a
    group by score, both following the field's metric like `Zvex.Query`
    (smallest first for L2, largest first for IP and cosine).
  - A group's `value` is zvec's string form of the field value: `"42"`,
    `"1.500000"`, `"true"`, or the string itself. Documents whose group field
    is null are grouped under `""`, indistinguishable from an empty string.
  - `doc_id` in results is unspecified: the zvec C API cannot request it for
    group-by queries.
  - Supported vector index types are HNSW, FLAT and IVF_RABITQ; zvec rejects
    group-by on IVF, Vamana and DiskANN indexes once the index is built (data
    not yet optimized into the index is still searched). Only dense query
    vectors are supported.
  """

  alias Zvex.GroupByQuery.Group
  alias Zvex.Vector

  @enforce_keys [:field, :vector, :group_by]
  defstruct [
    :field,
    :vector,
    :group_by,
    groups: 2,
    per_group: 3,
    filter: nil,
    output_fields: [],
    include_vector: false,
    params: nil
  ]

  @typedoc "A group-by vector query built with the fluent API."
  @type t :: %__MODULE__{
          field: String.t(),
          vector: binary(),
          group_by: String.t(),
          groups: pos_integer(),
          per_group: pos_integer(),
          filter: String.t() | nil,
          output_fields: [String.t()],
          include_vector: boolean(),
          params: nil | {:hnsw, keyword()} | {:flat, keyword()} | {:ivf_rabitq, keyword()}
        }

  @sparse_types [:sparse_vector_fp16, :sparse_vector_fp32]
  @max_u32 0xFFFFFFFF

  @doc """
  Creates a group-by query searching `field` with `vector`, grouped by the
  scalar field given as `:by`.

  Accepts a dense `Zvex.Vector` or a plain list of numbers (converted to
  `:fp32`). Sparse vectors are not supported.
  """
  @spec new(String.t(), Vector.t() | [number()], keyword()) :: t()
  def new(field, vector, opts) when is_binary(field) and is_list(opts) do
    by = Keyword.fetch!(opts, :by)

    unless is_binary(by) do
      raise ArgumentError, ":by must be a string field name, got: #{inspect(by)}"
    end

    %__MODULE__{field: field, vector: to_query_vector(vector), group_by: by}
  end

  @doc "Sets the maximum number of groups to return (default `2`)."
  @spec groups(t(), pos_integer()) :: t()
  def groups(%__MODULE__{} = q, n) when is_integer(n) and n > 0 and n <= @max_u32,
    do: %{q | groups: n}

  @doc "Sets the maximum number of results per group (default `3`)."
  @spec per_group(t(), pos_integer()) :: t()
  def per_group(%__MODULE__{} = q, n) when is_integer(n) and n > 0 and n <= @max_u32,
    do: %{q | per_group: n}

  @doc "Applies a zvec filter expression before grouping (e.g. `\"year > 2020\"`)."
  @spec filter(t(), String.t()) :: t()
  def filter(%__MODULE__{} = q, expr) when is_binary(expr), do: %{q | filter: expr}

  @doc "Restricts which scalar fields are returned. `[]` (default) returns all."
  @spec output_fields(t(), [String.t()]) :: t()
  def output_fields(%__MODULE__{} = q, fields) when is_list(fields),
    do: %{q | output_fields: fields}

  @doc "When `true`, includes vector data in each result (default `false`)."
  @spec include_vector(t(), boolean()) :: t()
  def include_vector(%__MODULE__{} = q, bool) when is_boolean(bool),
    do: %{q | include_vector: bool}

  @doc """
  Selects HNSW search params.

  ## Options

  - `:ef` (search-time expansion factor, 1 to 2048, default `300`), `:radius`, `:is_linear`, `:use_refiner`.

  zvec rejects `use_refiner: true` for group-by queries.
  """
  @spec hnsw(t(), keyword()) :: t()
  def hnsw(%__MODULE__{} = q, opts \\ []), do: %{q | params: {:hnsw, opts}}

  @doc """
  Selects FLAT search params, for a field with a `:flat` index.

  zvec rejects these params on other index types. For an exact linear scan on
  an HNSW field, use `hnsw(q, is_linear: true)`.

  ## Options

  - `:radius`, `:scale_factor` (default `10.0`).
  """
  @spec flat(t(), keyword()) :: t()
  def flat(%__MODULE__{} = q, opts \\ []), do: %{q | params: {:flat, opts}}

  @doc """
  Selects IVF-RaBitQ search params, only valid on a field with an `:ivf_rabitq` index.

  ## Options

  - `:nprobe` (clusters to probe, greater than 0, default `10`), `:scale_factor` (default `10.0`),
    `:radius` (default `0.0`), `:is_linear` (default `false`), `:use_refiner` (default `false`).

  zvec rejects `use_refiner: true` for group-by queries.
  """
  @spec ivf_rabitq(t(), keyword()) :: t()
  def ivf_rabitq(%__MODULE__{} = q, opts \\ []), do: %{q | params: {:ivf_rabitq, opts}}

  @doc """
  Executes the group-by query against the given collection.

  Returns `Zvex.GroupByQuery.Group` structs, best group first. zvec validates
  the query: an unknown vector or group-by field, an array or vector group-by
  field, an IVF, Vamana or DiskANN indexed vector field, or `use_refiner: true` return
  `{:error, Zvex.Error.t()}`. On a collection with no data zvec returns
  `{:ok, []}` before validating the group-by field.
  """
  @spec execute(t(), Zvex.Collection.t()) :: {:ok, [Group.t()]} | {:error, Zvex.Error.t()}
  def execute(%__MODULE__{} = q, %Zvex.Collection{} = collection) do
    case Zvex.Native.collection_group_by_query(collection.ref, to_native_map(q)) do
      {:ok, groups} -> {:ok, Enum.map(groups, &Group.from_native/1)}
      {:error, _} = err -> Zvex.Error.from_native(err)
    end
  end

  @doc "Like `execute/2` but raises on error."
  @spec execute!(t(), Zvex.Collection.t()) :: [Group.t()]
  def execute!(q, collection) do
    execute(q, collection) |> Zvex.Error.unwrap!()
  end

  @doc false
  @spec to_native_map(t()) :: map()
  def to_native_map(%__MODULE__{} = q) do
    %{
      field: q.field,
      vector: q.vector,
      group_by: q.group_by,
      groups: q.groups,
      per_group: q.per_group,
      filter: q.filter,
      output_fields: q.output_fields,
      include_vector: q.include_vector,
      params: convert_params(q.params)
    }
  end

  defp to_query_vector(%Vector{type: type}) when type in @sparse_types do
    raise ArgumentError,
          "sparse vector types are not supported for group-by queries; use a dense type"
  end

  defp to_query_vector(%Vector{data: data}), do: data
  defp to_query_vector(list) when is_list(list), do: Vector.from_list(list, :fp32).data

  defp convert_params(nil), do: nil
  defp convert_params({type, opts}), do: {type, Map.new(opts)}
end

defimpl Inspect, for: Zvex.GroupByQuery do
  import Inspect.Algebra

  def inspect(%Zvex.GroupByQuery{} = q, opts) do
    body =
      [
        concat(["field: ", to_doc(q.field, opts)]),
        concat(["by: ", to_doc(q.group_by, opts)]),
        concat(["groups: ", to_doc(q.groups, opts)]),
        concat(["per_group: ", to_doc(q.per_group, opts)]),
        "vector: <#{byte_size(q.vector)} bytes>",
        if(q.params, do: concat(["params: ", to_doc(q.params, opts)])),
        if(q.filter, do: concat(["filter: ", to_doc(q.filter, opts)])),
        if(q.output_fields != [],
          do: concat(["output_fields: ", to_doc(q.output_fields, opts)])
        ),
        if(q.include_vector, do: "include_vector: true")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.GroupByQuery<", body, ">"])
  end
end
