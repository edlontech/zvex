defmodule Zvex.IndexTypesIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.GroupByQuery
  alias Zvex.MultiQuery
  alias Zvex.MultiQuery.SubQuery
  alias Zvex.Query
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir

  @dimension 64
  @doc_count 200
  @top_k 10

  @options [
    ivf_rabitq: [n_list: 4, total_bits: 4, sample_count: 128],
    vamana: [
      max_degree: 32,
      search_list_size: 64,
      alpha: 1.5,
      saturate_graph: true,
      use_contiguous_memory: true,
      two_pass_build: false
    ],
    diskann: [max_degree: 32, list_size: 40, pq_chunk_num: 8]
  ]

  @defaults [
    ivf_rabitq: [n_list: 1024, total_bits: 7, sample_count: 0],
    vamana: [
      max_degree: 64,
      search_list_size: 100,
      alpha: 1.2,
      saturate_graph: false,
      use_contiguous_memory: false,
      two_pass_build: true
    ],
    diskann: [max_degree: 100, list_size: 50, pq_chunk_num: 0]
  ]

  defp schema(index_opts, dimension \\ @dimension) do
    Schema.new("index_types")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("grp", :string)
    |> Schema.add_field("v", :vector_fp32, dimension: dimension, index: index_opts)
  end

  defp vector(i), do: for(j <- 1..@dimension, do: :math.sin(i * 0.37 + j))

  # Creates a collection from `schema(index_opts)` with `opts` passed to
  # `Collection.create/3`, inserts @doc_count docs in groups "g0".."g2",
  # then flushes and optimizes it. `w_index: index_opts` in `opts` adds a
  # second vector field "w" with that index.
  defp create_seeded(dir, name, index_opts, opts \\ []) do
    {w_index, opts} = Keyword.pop(opts, :w_index)
    schema = schema(index_opts)

    schema =
      if w_index,
        do: Schema.add_field(schema, "w", :vector_fp32, dimension: @dimension, index: w_index),
        else: schema

    {:ok, coll} = Collection.create(Path.join(dir, name), schema, opts)
    on_exit(fn -> Collection.drop(coll) end)

    docs =
      for i <- 0..(@doc_count - 1) do
        doc =
          Document.new()
          |> Document.put_pk("#{i}")
          |> Document.put("id", "#{i}")
          |> Document.put("grp", "g#{rem(i, 3)}")
          |> Document.put("v", Vector.from_list(vector(i), :fp32))

        if w_index, do: Document.put(doc, "w", Vector.from_list(vector(i + 1), :fp32)), else: doc
      end

    assert {:ok, %{success: @doc_count}} = Collection.insert(coll, docs)
    assert :ok = Collection.flush(coll)
    assert :ok = Collection.optimize(coll)
    coll
  end

  defp field_index(coll) do
    {:ok, schema} = Collection.schema(coll)
    Enum.find(schema.fields, &(&1.name == "v")).index
  end

  defp query(coll, params_fun \\ & &1) do
    Query.new()
    |> Query.field("v")
    |> Query.vector(vector(7))
    |> Query.top_k(@top_k)
    |> params_fun.()
    |> Query.execute(coll)
  end

  defp seeded(dir, type),
    do: create_seeded(dir, "#{type}", [type: type, metric: :l2] ++ @options[type])

  for {type, options} <- @options do
    test "#{type} round-trips and queries", %{test_dir: dir} do
      index_opts = [type: unquote(type), metric: :l2] ++ unquote(options)
      coll = create_seeded(dir, "c", index_opts)

      assert Map.take(field_index(coll), Keyword.keys(index_opts)) == Map.new(index_opts)
      assert {:ok, results} = query(coll)
      assert length(results) == @top_k
    end
  end

  for {type, defaults} <- @defaults do
    test "#{type} without options reads back zvec defaults", %{test_dir: dir} do
      {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(type: unquote(type)))

      assert Map.take(field_index(coll), Keyword.keys(unquote(defaults))) ==
               Map.new(unquote(defaults))
    end
  end

  test "integer accepted for float option", %{test_dir: dir} do
    {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(type: :vamana, alpha: 1))
    assert %{alpha: 1.0} = field_index(coll)
  end

  test "float overflow is rejected", %{test_dir: dir} do
    assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} =
             Collection.create(Path.join(dir, "c"), schema(type: :vamana, alpha: 1.0e300))

    assert msg =~ "alpha"
  end

  test "ivf_rabitq rejects small dimension", %{test_dir: dir} do
    assert {:error, _} =
             Collection.create(Path.join(dir, "c"), schema([type: :ivf_rabitq], 32))
  end

  test "create_index adds a vamana index", %{test_dir: dir} do
    {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(nil))

    assert :ok = Collection.create_index(coll, "v", type: :vamana, metric: :l2)
    assert %{type: :vamana} = field_index(coll)
  end

  describe "quantizers" do
    @pq [num_chunk: 16, num_bits: 8, fast_scan: false, opq_iter: 5, opq_pq_iter: 4]

    test "ivf with pq round-trips and queries", %{test_dir: dir} do
      index_opts = [
        type: :ivf,
        metric: :l2,
        n_list: 4,
        quantize: :pq,
        pq: @pq,
        enable_rotate: true
      ]

      coll = create_seeded(dir, "c", index_opts)

      assert {:ok, [_ | _]} = query(coll)
      assert {:ok, [_ | _]} = query(coll, &Query.ivf(&1, nprobe: 4))
      assert %{quantize: :pq, pq: @pq, enable_rotate: true} = field_index(coll)
    end

    test "pq on hnsw is rejected", %{test_dir: dir} do
      assert {:error, _} =
               Collection.create(Path.join(dir, "c"), schema(type: :hnsw, quantize: :pq, pq: []))
    end

    test "quantize pq on hnsw without pq options is rejected", %{test_dir: dir} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(Path.join(dir, "c"), schema(type: :hnsw, quantize: :pq))
    end

    test "pq without quantize pq is rejected", %{test_dir: dir} do
      index_opts = [type: :ivf, metric: :l2, pq: [num_chunk: 16]]

      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(Path.join(dir, "c"), schema(index_opts))
    end

    test "invalid pq bits are rejected", %{test_dir: dir} do
      index_opts = [type: :ivf, metric: :l2, quantize: :pq, pq: [num_bits: 5]]

      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               Collection.create(Path.join(dir, "c"), schema(index_opts))
    end

    test "non-keyword pq is rejected", %{test_dir: dir} do
      index_opts = [type: :ivf, metric: :l2, quantize: :pq, pq: [16]]

      assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} =
               Collection.create(Path.join(dir, "c"), schema(index_opts))

      assert msg =~ "pq"
    end

    test "unknown pq keys are rejected", %{test_dir: dir} do
      for pq <- [%{"num_bits" => 5}, [num_bitz: 4]] do
        index_opts = [type: :ivf, metric: :l2, quantize: :pq, pq: pq]

        assert {:error, %Zvex.Error.Invalid.Argument{}} =
                 Collection.create(Path.join(dir, "c"), schema(index_opts))
      end
    end

    test "enable_rotate round-trips on hnsw", %{test_dir: dir} do
      {:ok, rotated} =
        Collection.create(
          Path.join(dir, "rotated"),
          schema(type: :hnsw, quantize: :int8, enable_rotate: true)
        )

      {:ok, plain} =
        Collection.create(Path.join(dir, "plain"), schema(type: :hnsw, quantize: :int8))

      assert %{enable_rotate: true} = field_index(rotated)
      assert %{enable_rotate: false} = field_index(plain)
    end

    test "quantize rabitq pairs only with ivf_rabitq", %{test_dir: dir} do
      for {name, index_opts} <- [
            hnsw: [type: :hnsw, metric: :l2, quantize: :rabitq],
            ivf_rabitq: [type: :ivf_rabitq, metric: :l2, quantize: :int8]
          ] do
        assert {:error, %Zvex.Error.Invalid.Argument{}} =
                 Collection.create(Path.join(dir, "#{name}"), schema(index_opts))
      end

      {:ok, coll} =
        Collection.create(
          Path.join(dir, "explicit"),
          schema(type: :ivf_rabitq, metric: :l2, quantize: :rabitq)
        )

      assert %{type: :ivf_rabitq, quantize: :rabitq} = field_index(coll)
    end

    test "ivf_rabitq readback has no enable_rotate", %{test_dir: dir} do
      {:ok, coll} = Collection.create(Path.join(dir, "c"), schema(type: :ivf_rabitq, metric: :l2))

      assert %{type: :ivf_rabitq, quantize: :rabitq, enable_rotate: nil} = field_index(coll)
    end
  end

  describe "query params" do
    test "ivf_rabitq params query", %{test_dir: dir} do
      coll = seeded(dir, :ivf_rabitq)

      assert {:ok, results} = query(coll, &Query.ivf_rabitq(&1, nprobe: 4, scale_factor: 5.0))
      assert length(results) == @top_k

      assert {:ok, [_ | _]} =
               GroupByQuery.new("v", vector(7), by: "grp")
               |> GroupByQuery.ivf_rabitq(nprobe: 4)
               |> GroupByQuery.execute(coll)
    end

    test "vamana params query", %{test_dir: dir} do
      coll = seeded(dir, :vamana)

      assert {:ok, results} = query(coll, &Query.vamana(&1, ef_search: 64))
      assert length(results) == @top_k
      assert {:ok, [_ | _]} = query(coll, &Query.vamana/1)
    end

    test "diskann params query", %{test_dir: dir} do
      coll = seeded(dir, :diskann)

      assert {:ok, results} = query(coll, &Query.diskann(&1, list_size: 100, radius: 0.0))
      assert length(results) == @top_k
      assert {:ok, [_ | _]} = query(coll, &Query.diskann/1)
    end

    test "sub-query params on new types", %{test_dir: dir} do
      index_opts = [type: :vamana, metric: :l2] ++ @options[:vamana]
      coll = create_seeded(dir, "c", index_opts, w_index: index_opts)

      assert {:ok, [_ | _]} =
               MultiQuery.new()
               |> MultiQuery.add(SubQuery.new("v", vector(7)) |> SubQuery.vamana(ef_search: 64))
               |> MultiQuery.add(SubQuery.new("w", vector(8)) |> SubQuery.vamana())
               |> MultiQuery.execute(coll)
    end

    test "integer scale_factor accepted", %{test_dir: dir} do
      coll = seeded(dir, :ivf_rabitq)

      assert {:ok, [_ | _]} = query(coll, &Query.ivf_rabitq(&1, scale_factor: 5))
    end

    test "zero search params return errors", %{test_dir: dir} do
      assert {:error, _} = query(seeded(dir, :vamana), &Query.vamana(&1, ef_search: 0))
      assert {:error, _} = query(seeded(dir, :ivf_rabitq), &Query.ivf_rabitq(&1, nprobe: 0))
    end

    test "group-by without params on vamana or diskann returns an error", %{test_dir: dir} do
      for type <- [:vamana, :diskann] do
        assert {:error, _} =
                 GroupByQuery.new("v", vector(7), by: "grp")
                 |> GroupByQuery.execute(seeded(dir, type))
      end
    end

    test "mismatched params type is rejected", %{test_dir: dir} do
      coll = seeded(dir, :ivf_rabitq)

      assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} = query(coll, &Query.vamana/1)
      assert msg =~ "IVF_RABITQ"
      assert msg =~ "VAMANA"
    end

    test "wrong-type query option is rejected", %{test_dir: dir} do
      hnsw = create_seeded(dir, "hnsw", type: :hnsw, metric: :l2)

      assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} =
               query(hnsw, &Query.hnsw(&1, ef: "x"))

      assert msg =~ "ef"

      assert {:error, %Zvex.Error.Invalid.Argument{message: msg}} =
               query(seeded(dir, :vamana), &Query.vamana(&1, ef_search: 1.5))

      assert msg =~ "ef_search"
    end
  end
end
