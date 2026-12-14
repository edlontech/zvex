defmodule Zvex.Collection.Schema do
  @moduledoc """
  Schema builder for zvec collections.

  Building and editing return new Elixir structs. They never modify an open
  collection. Edits by field name raise `ArgumentError` for a missing field.
  Use `validate/1` to check the finished definition before creation.

  ## Example

      Zvex.Collection.Schema.new("my_collection")
      |> Zvex.Collection.Schema.add_field("id", :string, primary_key: true)
      |> Zvex.Collection.Schema.add_field("embedding", :vector_fp32,
           dimension: 768,
           index: [type: :hnsw, metric: :cosine, m: 16, ef_construction: 200])
      |> Zvex.Collection.Schema.add_field("category", :string,
           nullable: true, index: [type: :invert])
      |> Zvex.Collection.Schema.add_field("body", :string,
           index: [type: :fts, filters: [:lowercase, :stemmer]])
  """

  alias Zvex.Collection.Schema.IndexParams

  defstruct [:name, fields: [], max_doc_count_per_segment: nil]

  @typedoc """
  A collection schema definition.

  - `:name` — collection name, must be a non-empty string.
  - `:fields` — ordered list of field definitions.
  - `:max_doc_count_per_segment` — optional cap on documents per segment.
  """
  @type t :: %__MODULE__{
          name: String.t(),
          fields: [field()],
          max_doc_count_per_segment: pos_integer() | nil
        }

  @typedoc """
  A single field definition within a schema.

  - `:name` — field name (must be unique within the schema).
  - `:data_type` — one of the atoms from `Zvex.Types.data_types/0`.
  - `:primary_key` — exactly one field per schema must be `true` (must be `:string` type).
  - `:nullable` — whether the field accepts null values.
  - `:dimension` — required for vector types, must be `> 0`.
  - `:index` — optional `Zvex.Collection.Schema.IndexParams` for the field.
  """
  @type field :: %{
          name: String.t(),
          data_type: atom(),
          primary_key: boolean(),
          nullable: boolean(),
          dimension: non_neg_integer(),
          index: IndexParams.t() | nil
        }

  @vector_types ~w(vector_fp32 vector_fp16 vector_fp64 vector_int4 vector_int8
                    vector_int16 vector_binary32 vector_binary64
                    sparse_vector_fp16 sparse_vector_fp32)a

  @scalar_types ~w(string int32 int64 uint32 uint64 float double bool binary
                    array_string array_int32 array_int64 array_uint32 array_uint64
                    array_float array_double array_bool array_binary)a

  @all_types @vector_types ++ @scalar_types

  @vector_index_types ~w(hnsw ivf flat ivf_rabitq vamana diskann)a
  @scalar_index_types ~w(invert fts)a

  @doc "Creates a new empty schema with the given collection `name`."
  @spec new(String.t()) :: t()
  def new(name) when is_binary(name), do: %__MODULE__{name: name}

  @doc """
  Appends a field to the schema.

  ## Options

  - `:primary_key` — marks this field as the primary key (default `false`).
    Exactly one `:string` field must be the primary key.
  - `:nullable` — allows null values (default `false`, forced `false` for primary keys).
  - `:dimension` — vector dimension, required for vector data types (default `0`).
  - `:index` — keyword list of index parameters forwarded to
    `Zvex.Collection.Schema.IndexParams.from_opts/1`. Must include `:type`.
  """
  @spec add_field(t(), String.t(), atom(), keyword()) :: t()
  def add_field(%__MODULE__{} = schema, name, data_type, opts \\ []) do
    primary_key = Keyword.get(opts, :primary_key, false)
    nullable = if primary_key, do: false, else: Keyword.get(opts, :nullable, false)
    dimension = Keyword.get(opts, :dimension, 0)

    index =
      case Keyword.get(opts, :index) do
        nil -> nil
        index_opts -> IndexParams.from_opts(index_opts)
      end

    field = %{
      name: name,
      data_type: data_type,
      primary_key: primary_key,
      nullable: nullable,
      dimension: dimension,
      index: index
    }

    %{schema | fields: schema.fields ++ [field]}
  end

  @doc "Changes the collection name in the schema."
  @spec rename(t(), String.t()) :: t()
  def rename(%__MODULE__{} = schema, name) when is_binary(name), do: %{schema | name: name}

  @doc """
  Changes `:name`, `:data_type`, `:dimension`, `:primary_key` or `:nullable`
  in place in the field order. Preserves unspecified options and the index.
  Primary keys are always non-nullable.
  """
  @spec alter_field(t(), String.t(), keyword()) :: t()
  def alter_field(schema, name, changes) do
    changes = Keyword.validate!(changes, [:name, :data_type, :dimension, :primary_key, :nullable])

    update_field(schema, name, fn field ->
      updated = Map.merge(field, Map.new(changes))
      if updated.primary_key, do: %{updated | nullable: false}, else: updated
    end)
  end

  @doc "Removes the named field and its index."
  @spec drop_field(t(), String.t()) :: t()
  def drop_field(%__MODULE__{} = schema, name) do
    %{schema | fields: List.delete_at(schema.fields, field_position!(schema, name))}
  end

  @doc "Sets or replaces a field's index using the same options as `add_field/4`."
  @spec add_index(t(), String.t(), keyword()) :: t()
  def add_index(schema, name, opts),
    do: update_field(schema, name, &%{&1 | index: IndexParams.from_opts(opts)})

  @doc "Clears a field's index, leaving the field definition intact."
  @spec drop_index(t(), String.t()) :: t()
  def drop_index(schema, name), do: update_field(schema, name, &%{&1 | index: nil})

  defp update_field(%__MODULE__{} = schema, name, fun) do
    %{schema | fields: List.update_at(schema.fields, field_position!(schema, name), fun)}
  end

  defp field_position!(schema, name) do
    Enum.find_index(schema.fields, &(&1.name == name)) ||
      raise ArgumentError, "unknown field: #{inspect(name)}"
  end

  @typedoc "Field categories match `Zvex.Collection.field_names/2`."
  @type category :: :all | :forward | :indexed | :vector

  @doc """
  Lists fields in definition order. `:forward` selects non-vector fields,
  `:indexed` selects indexed forward fields, and `:vector` includes sparse vectors.
  """
  @spec fields(t(), category()) :: [field()]
  def fields(schema, category \\ :all)
  def fields(%__MODULE__{fields: fields}, :all), do: fields
  def fields(schema, :forward), do: Enum.filter(schema.fields, &(&1.data_type in @scalar_types))
  def fields(schema, :vector), do: Enum.filter(schema.fields, &(&1.data_type in @vector_types))
  def fields(schema, :indexed), do: Enum.filter(fields(schema, :forward), & &1.index)

  @doc "Returns the named field or `nil` if absent from the requested category."
  @spec field(t(), String.t(), category()) :: field() | nil
  def field(schema, name, category \\ :all),
    do: Enum.find(fields(schema, category), &(&1.name == name))

  @doc "Sets the maximum number of documents per segment. Must be a positive integer."
  @spec max_doc_count_per_segment(t(), pos_integer()) :: t()
  def max_doc_count_per_segment(%__MODULE__{} = schema, count),
    do: %{schema | max_doc_count_per_segment: count}

  @doc """
  Validates the schema, checking:

  - Name is a non-empty string
  - At least one field is defined
  - Exactly one `:string` primary key field
  - All field names are unique
  - All data types are recognized
  - Vector fields have `dimension > 0`
  - Index types are compatible with their field's data type
  - `max_doc_count_per_segment` (if set) is a positive integer
  """
  @spec validate(t()) :: :ok | {:error, Zvex.Error.t()}
  def validate(%__MODULE__{} = schema) do
    with :ok <- validate_name(schema.name),
         :ok <- validate_fields_present(schema.fields),
         :ok <- validate_primary_key(schema.fields),
         :ok <- validate_field_names_unique(schema.fields),
         :ok <- validate_data_types(schema.fields),
         :ok <- validate_vector_dimensions(schema.fields),
         :ok <- validate_index_compatibility(schema.fields) do
      validate_max_doc_count(schema.max_doc_count_per_segment)
    end
  end

  @doc """
  Runs `validate/1` and zvec's schema checks without creating a collection.
  This also checks engine limits, names and supported vector types.
  """
  @spec validate_native(t()) :: :ok | {:error, Zvex.Error.t()}
  def validate_native(%__MODULE__{} = schema) do
    with :ok <- validate(schema) do
      schema |> to_native() |> Zvex.Native.schema_validate() |> Zvex.Error.from_native()
    end
  end

  @typedoc "Element and index metadata reported by zvec for a field."
  @type field_info :: %{
          element_data_type: atom(),
          element_data_size: non_neg_integer(),
          array: boolean(),
          vector: boolean(),
          dense_vector: boolean(),
          sparse_vector: boolean(),
          has_invert_index: boolean()
        }

  @doc """
  Returns zvec's metadata for a field from `field/2` or `fields/1`.
  Arrays report their element type. Other fields retain their data type.
  `:element_data_size` is in bytes and is zero for vectors and variable-size types.
  """
  @spec field_info(field()) :: {:ok, field_info()} | {:error, Zvex.Error.t()}
  def field_info(field) do
    field |> native_field() |> Zvex.Native.field_schema_info() |> Zvex.Error.from_native()
  end

  @doc "Checks one field with zvec, independently of collection and primary key rules."
  @spec validate_field(field()) :: :ok | {:error, Zvex.Error.t()}
  def validate_field(field) do
    field |> native_field() |> Zvex.Native.field_schema_validate() |> Zvex.Error.from_native()
  end

  @doc false
  @spec to_native(t()) :: map()
  def to_native(%__MODULE__{} = schema) do
    %{
      name: schema.name,
      max_doc_count_per_segment: schema.max_doc_count_per_segment,
      fields: Enum.map(schema.fields, &native_field/1)
    }
  end

  defp native_field(field) do
    base = Map.take(field, [:name, :data_type, :nullable, :dimension])

    case field.index do
      nil ->
        base

      %IndexParams{} = idx ->
        Map.put(base, :index, idx |> Map.from_struct() |> IndexParams.to_native())
    end
  end

  @doc false
  def vector_types, do: @vector_types
  @doc false
  def scalar_types, do: @scalar_types

  defp validate_name(name) when is_binary(name) and byte_size(name) > 0, do: :ok
  defp validate_name(_), do: validation_error("collection name must be a non-empty string")

  defp validate_fields_present([_ | _]), do: :ok
  defp validate_fields_present(_), do: validation_error("schema must have at least one field")

  defp validate_primary_key(fields) do
    pk_fields = Enum.filter(fields, & &1.primary_key)

    case length(pk_fields) do
      0 ->
        validation_error("schema must have exactly one primary key field")

      1 ->
        [pk] = pk_fields

        if pk.data_type == :string,
          do: :ok,
          else: validation_error("primary key field must be of type :string")

      _ ->
        validation_error("schema must have exactly one primary key field")
    end
  end

  defp validate_field_names_unique(fields) do
    names = Enum.map(fields, & &1.name)

    if length(names) == length(Enum.uniq(names)),
      do: :ok,
      else: validation_error("field names must be unique")
  end

  defp validate_data_types(fields) do
    invalid = Enum.find(fields, fn f -> f.data_type not in @all_types end)

    if invalid,
      do: validation_error("unknown data type: #{inspect(invalid.data_type)}"),
      else: :ok
  end

  defp validate_vector_dimensions(fields) do
    invalid =
      Enum.find(fields, fn f ->
        f.data_type in @vector_types and f.dimension <= 0
      end)

    if invalid,
      do: validation_error("vector field '#{invalid.name}' must have dimension > 0"),
      else: :ok
  end

  defp validate_index_compatibility(fields) do
    invalid =
      Enum.find(fields, fn f ->
        f.index != nil and not index_compatible?(f.data_type, f.index.type)
      end)

    if invalid,
      do:
        validation_error(
          "index type :#{invalid.index.type} is incompatible with data type :#{invalid.data_type} on field '#{invalid.name}'"
        ),
      else: :ok
  end

  defp validate_max_doc_count(nil), do: :ok
  defp validate_max_doc_count(n) when is_integer(n) and n > 0, do: :ok

  defp validate_max_doc_count(_),
    do: validation_error("max_doc_count_per_segment must be a positive integer")

  defp index_compatible?(:string, :fts), do: true
  defp index_compatible?(_data_type, :fts), do: false

  defp index_compatible?(data_type, index_type) when data_type in @vector_types,
    do: index_type in @vector_index_types

  defp index_compatible?(data_type, index_type) when data_type in @scalar_types,
    do: index_type in @scalar_index_types

  defp validation_error(message),
    do: {:error, Zvex.Error.Invalid.Argument.exception(message: message)}
end

defimpl Inspect, for: Zvex.Collection.Schema do
  import Inspect.Algebra

  def inspect(%Zvex.Collection.Schema{} = s, opts) do
    field_summaries =
      Enum.map(s.fields, fn f ->
        tags =
          [
            if(f.primary_key, do: "pk", else: nil),
            if(f.nullable, do: "nullable", else: nil),
            if(f.dimension > 0, do: "dim=#{f.dimension}", else: nil)
          ]
          |> Enum.reject(&is_nil/1)

        suffix = if tags == [], do: "", else: " [#{Enum.join(tags, ", ")}]"
        "#{f.name}: #{f.data_type}#{suffix}"
      end)

    pairs = [{"name", s.name}]

    pairs =
      if s.max_doc_count_per_segment,
        do: pairs ++ [{"max_doc_count_per_segment", s.max_doc_count_per_segment}],
        else: pairs

    pairs = pairs ++ [{"fields", field_summaries}]

    body =
      pairs
      |> Enum.map(fn {k, v} -> concat([k, ": ", to_doc(v, opts)]) end)
      |> Enum.intersperse(", ")
      |> concat()

    concat(["#Zvex.Collection.Schema<", body, ">"])
  end
end
