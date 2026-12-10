defmodule Zvex.GroupByQueryIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.GroupByQuery
  alias Zvex.GroupByQuery.Group
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir
  setup :create_collection

  @zero [0.0, 0.0, 0.0, 0.0]

  defp schema(embedding_index \\ [type: :hnsw, metric: :l2]) do
    Schema.new("group_by_test")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("group_id", :int64)
    |> Schema.add_field("tag", :string, nullable: true)
    |> Schema.add_field("dense", :vector_fp32, dimension: 4, index: embedding_index)
    |> Schema.add_field("dense_flat", :vector_fp32,
      dimension: 4,
      index: [type: :flat, metric: :l2]
    )
  end

  defp create_collection(%{test_dir: test_dir}) do
    coll = new_collection(test_dir, "coll", schema())
    seed(coll, 0..11)
    %{collection: coll}
  end

  defp new_collection(test_dir, name, schema) do
    {:ok, coll} = Collection.create(Path.join(test_dir, name), schema)
    on_exit(fn -> Collection.drop(coll) end)
    coll
  end

  # Doc i has group_id rem(i, 3), tag "t<rem(i, 2)>" for i < 8 (none after),
  # and both vectors [i, i, i, i], so L2 distance from zero grows with i.
  defp seed(coll, range) do
    docs =
      for i <- range do
        doc =
          Document.new()
          |> Document.put_pk("#{i}")
          |> Document.put("id", "#{i}")
          |> Document.put("group_id", rem(i, 3))
          |> Document.put("dense", Vector.from_list(List.duplicate(i * 1.0, 4), :fp32))
          |> Document.put("dense_flat", Vector.from_list(List.duplicate(i * 1.0, 4), :fp32))

        if i < 8, do: Document.put(doc, "tag", "t#{rem(i, 2)}"), else: doc
      end

    count = Enum.count(range)
    assert {:ok, %{success: ^count}} = Collection.insert(coll, docs)
    assert :ok = Collection.flush(coll)
  end

  defp query(by \\ "group_id"), do: GroupByQuery.new("dense", @zero, by: by)

  defp pks(%Group{results: results}), do: Enum.map(results, & &1.pk)

  describe "grouping" do
    test "defaults return two groups of at most three", %{collection: coll} do
      assert {:ok, [_, _] = groups} = GroupByQuery.execute(query(), coll)
      assert Enum.all?(groups, &(length(&1.results) in 1..3))
    end

    test "groups and per_group are honored and ordered", %{collection: coll} do
      assert {:ok, groups} =
               query()
               |> GroupByQuery.groups(3)
               |> GroupByQuery.per_group(2)
               |> GroupByQuery.execute(coll)

      assert Enum.map(groups, & &1.value) == ["0", "1", "2"]
      assert Enum.map(groups, &pks/1) == [["0", "3"], ["1", "4"], ["2", "5"]]

      for %Group{results: results} <- groups do
        scores = Enum.map(results, & &1.score)
        assert scores == Enum.sort(scores)
      end
    end

    test "null group values group under empty string", %{collection: coll} do
      assert {:ok, groups} = query("tag") |> GroupByQuery.groups(3) |> GroupByQuery.execute(coll)
      assert %Group{} = empty = Enum.find(groups, &(&1.value == ""))
      assert [_ | _] = pks(empty)
      assert Enum.all?(pks(empty), &(&1 in ~w(8 9 10 11)))
    end

    test "repeated execution is stable", %{collection: coll} do
      q = query() |> GroupByQuery.groups(3)
      {:ok, first} = GroupByQuery.execute(q, coll)
      summary = fn groups -> Enum.map(groups, &{&1.value, pks(&1)}) end

      for _ <- 1..50 do
        assert {:ok, groups} = GroupByQuery.execute(q, coll)
        assert summary.(groups) == summary.(first)
      end
    end

    test "empty collection returns no groups", %{test_dir: test_dir} do
      coll = new_collection(test_dir, "empty", schema())
      assert {:ok, []} = GroupByQuery.execute(query(), coll)
    end
  end

  describe "settings" do
    test "filter restricts results", %{collection: coll} do
      assert {:ok, [_ | _] = groups} =
               query()
               |> GroupByQuery.groups(3)
               |> GroupByQuery.filter("group_id != 0")
               |> GroupByQuery.execute(coll)

      refute Enum.any?(groups, &(&1.value == "0"))
    end

    test "output_fields restricts fields", %{collection: coll} do
      assert {:ok, [_, _] = groups} =
               query() |> GroupByQuery.output_fields(["group_id"]) |> GroupByQuery.execute(coll)

      for %Group{results: results} <- groups do
        assert [_ | _] = results
        assert Enum.all?(results, &(Map.keys(&1.fields) == ["group_id"]))
      end
    end

    test "include_vector returns vectors", %{collection: coll} do
      assert {:ok, [_, _] = groups} =
               query() |> GroupByQuery.include_vector(true) |> GroupByQuery.execute(coll)

      for %Group{results: results} <- groups do
        assert [_ | _] = results
        assert Enum.all?(results, &match?({:vector_fp32, _}, &1.fields["dense"]))
      end
    end

    test "flat params on a FLAT index", %{collection: coll} do
      flat_field = GroupByQuery.new("dense_flat", @zero, by: "group_id")

      # zvec 0.9.0 rejects the HNSW-based params flat/2 sends on a FLAT index;
      # a FLAT index already scans linearly without params.
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               flat_field |> GroupByQuery.flat() |> GroupByQuery.execute(coll)

      assert {:ok, [_, _]} = GroupByQuery.execute(flat_field, coll)
      assert {:ok, [_, _]} = query() |> GroupByQuery.flat() |> GroupByQuery.execute(coll)
    end
  end

  describe "errors" do
    test "unknown group-by field returns error", %{collection: coll} do
      assert {:error, %Zvex.Error.Invalid.Argument{}} =
               GroupByQuery.execute(query("nope"), coll)
    end

    test "unknown vector field returns error", %{collection: coll} do
      q = GroupByQuery.new("nope", @zero, by: "group_id")
      assert {:error, %Zvex.Error.Invalid.Argument{}} = GroupByQuery.execute(q, coll)
    end

    test "refiner is rejected", %{collection: coll} do
      q = query() |> GroupByQuery.hnsw(use_refiner: true)
      assert {:error, %{__exception__: true}} = GroupByQuery.execute(q, coll)
    end

    test "IVF index is rejected", %{test_dir: test_dir} do
      coll =
        new_collection(
          test_dir,
          "ivf",
          schema(type: :ivf, metric: :l2, n_list: 1, n_iters: 5)
        )

      seed(coll, 0..5)
      # Unoptimized data is searched without the IVF index; zvec rejects
      # group-by only once the index is built.
      assert :ok = Collection.optimize(coll)
      assert {:error, %{__exception__: true}} = GroupByQuery.execute(query(), coll)
      assert Process.alive?(self())
    end

    test "ivf params are rejected", %{collection: coll} do
      q = %{query() | params: {:ivf, []}}
      assert {:error, %Zvex.Error.Invalid.Argument{}} = GroupByQuery.execute(q, coll)
    end

    test "non-binary output fields return error", %{collection: coll} do
      q = query() |> GroupByQuery.output_fields(["group_id", :tag])
      assert {:error, %Zvex.Error.Invalid.Argument{}} = GroupByQuery.execute(q, coll)
    end

    test "non-boolean include_vector returns error", %{collection: coll} do
      map = %{GroupByQuery.to_native_map(query()) | include_vector: "yes"}

      assert {:error, {:invalid_argument, _}} =
               Zvex.Native.collection_group_by_query(coll.ref, map)
    end

    test "returns error when collection is closed", %{collection: coll} do
      :ok = Collection.close(coll)

      assert {:error, %Zvex.Error.Invalid.FailedPrecondition{}} =
               GroupByQuery.execute(query(), coll)
    end

    test "execute! raises on error", %{collection: coll} do
      assert_raise Zvex.Error.Invalid.Argument, fn ->
        GroupByQuery.execute!(query("nope"), coll)
      end
    end
  end
end
