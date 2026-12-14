defmodule Zvex.DocumentIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir

  defp test_schema do
    Schema.new("test_collection")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("embedding", :vector_fp32, dimension: 4)
    |> Schema.add_field("title", :string, nullable: true)
  end

  defp build_doc(id, embedding_values, title \\ nil) do
    doc =
      Document.new()
      |> Document.put_pk(id)
      |> Document.put("id", id)
      |> Document.put("embedding", Vector.from_list(embedding_values, :fp32))

    if title, do: Document.put(doc, "title", title), else: doc
  end

  defp create_collection(%{test_dir: test_dir}) do
    path = Path.join(test_dir, "coll")
    {:ok, coll} = Collection.create(path, test_schema())
    on_exit(fn -> Collection.close(coll) end)
    %{collection: coll}
  end

  test "serialized metadata cannot override an explicit insert", %{test_dir: dir} do
    coll = Collection.create!(Path.join(dir, "metadata"), test_schema())
    on_exit(fn -> Collection.close(coll) end)
    doc = build_doc("one", [1.0, 2.0, 3.0, 4.0])
    tagged = %{doc | operator: :delete, doc_id: 999, score: 0.75}
    restored = tagged |> Document.serialize!() |> Document.deserialize!()
    assert restored.operator == :delete
    assert Document.to_native_maps(restored) == Document.to_native_maps(doc)
    assert {:ok, %{success: 1}} = Collection.insert(coll, restored)
    assert {:ok, [%Document{pk: "one"}]} = Collection.fetch(coll, ["one"])
  end

  describe "insert + fetch round-trip" do
    setup [:create_collection]

    test "single doc insert and fetch preserves pk and fields", %{collection: coll} do
      doc = build_doc("doc-1", [1.0, 2.0, 3.0, 4.0], "Hello")

      assert {:ok, %{success: 1, errors: 0}} = Collection.insert(coll, doc)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["doc-1"])
      assert %Document{pk: "doc-1"} = fetched
      assert {"title", {:string, "Hello"}} in Enum.to_list(fetched.fields)
    end
  end

  test "numeric lists retain their types alongside a dense vector on every read path", %{
    test_dir: dir
  } do
    arrays = [
      {"ints", :array_int32, [-2_147_483_648, 0, 2_147_483_647]},
      {"longs", :array_int64, [-9_000_000_000, 42]},
      {"uints", :array_uint32, [0, 4_294_967_295]},
      {"ulongs", :array_uint64, [0, 18_446_744_073_709_551_615]},
      {"floats", :array_float, [1.5, -0.5]},
      {"doubles", :array_double, [1.25, 2.5]},
      {"empty", :array_float, []}
    ]

    base = Schema.add_index(test_schema(), "embedding", type: :hnsw, metric: :l2)

    schema =
      Enum.reduce(arrays, base, fn {name, type, _}, acc -> Schema.add_field(acc, name, type) end)

    coll = Collection.create!(Path.join(dir, "numeric"), schema)
    on_exit(fn -> Collection.close(coll) end)
    vec = [1.0, 2.0, 3.0, 4.0]

    doc =
      Enum.reduce(arrays, build_doc("one", vec), fn {name, type, values}, acc ->
        Document.put(acc, name, values, type)
      end)

    assert {:ok, %{success: 1}} = Collection.insert(coll, doc)
    assert {:ok, [fetched]} = Collection.fetch(coll, ["one"])
    [streamed] = Enum.to_list(Collection.stream!(coll))
    query = Zvex.Query.new() |> Zvex.Query.field("embedding") |> Zvex.Query.vector(vec)
    assert {:ok, [result]} = Zvex.Query.execute(query, coll)

    for item <- [fetched, streamed, result], {name, type, values} <- arrays do
      assert item.fields[name] == {type, values}
    end
  end

  test "string arrays survive fetch, query and streaming", %{test_dir: dir} do
    schema =
      test_schema()
      |> Schema.add_index("embedding", type: :hnsw, metric: :l2)
      |> Schema.add_field("tags", :array_string)

    coll = Collection.create!(Path.join(dir, "tags"), schema)
    on_exit(fn -> Collection.close(coll) end)
    vec = [1.0, 2.0, 3.0, 4.0]
    tags = ["abc", "def"]
    doc = build_doc("one", vec) |> Document.put("tags", tags, :array_string)
    assert {:ok, %{success: 1}} = Collection.insert(coll, doc)
    assert {:ok, [fetched]} = Collection.fetch(coll, ["one"])
    [streamed] = Enum.to_list(Collection.stream!(coll))

    assert {:ok, [result]} =
             Zvex.Query.new()
             |> Zvex.Query.field("embedding")
             |> Zvex.Query.vector(vec)
             |> Zvex.Query.execute(coll)

    for item <- [fetched, streamed, result] do
      assert item.pk == "one"
      assert item.fields["tags"] == {:array_string, tags}
    end
  end

  describe "binary fields" do
    test "read back as binary with every byte, via fetch, query and stream", %{
      test_dir: test_dir
    } do
      schema =
        Schema.new("binary_fields")
        |> Schema.add_field("id", :string, primary_key: true)
        |> Schema.add_field("blob", :binary)
        |> Schema.add_field("title", :string)
        |> Schema.add_field("embedding", :vector_fp32,
          dimension: 4,
          index: [type: :hnsw, metric: :l2]
        )

      {:ok, coll} = Collection.create(Path.join(test_dir, "bin"), schema)
      on_exit(fn -> Collection.close(coll) end)

      doc =
        build_doc("a", [1.0, 1.0, 1.0, 1.0])
        |> Document.put("blob", <<65, 0, 66>>, :binary)
        |> Document.put("title", "t")

      assert {:ok, %{success: 1}} = Collection.insert(coll, doc)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["a"])

      assert {:ok, [result]} =
               Zvex.Query.new()
               |> Zvex.Query.field("embedding")
               |> Zvex.Query.vector([1.0, 1.0, 1.0, 1.0])
               |> Zvex.Query.execute(coll)

      [streamed] = Enum.to_list(Collection.stream!(coll))

      for fields <- [fetched.fields, result.fields, streamed.fields] do
        assert fields["blob"] == {:binary, <<65, 0, 66>>}
        assert fields["title"] == {:string, "t"}
      end
    end
  end

  describe "NUL bytes" do
    setup [:create_collection]

    test "keys and output fields with NUL are rejected, not truncated", %{collection: coll} do
      assert {:ok, _} = Collection.insert(coll, build_doc("a", [1.0, 1.0, 1.0, 1.0]))

      assert {:error, %Zvex.Error.Invalid.Argument{}} = Collection.delete(coll, ["a\0b"])
      assert {:error, %Zvex.Error.Invalid.Argument{}} = Collection.fetch(coll, ["a\0b"])
      assert {:ok, [%Document{pk: "a"}]} = Collection.fetch(coll, ["a"])

      assert_raise Zvex.Error.Invalid.Argument, fn ->
        coll |> Collection.stream!(output_fields: ["title\0x"]) |> Enum.to_list()
      end
    end
  end

  describe "batch insert" do
    setup [:create_collection]

    test "inserts multiple docs and fetches all", %{collection: coll} do
      docs =
        for i <- 1..5 do
          build_doc("batch-#{i}", [1.0, 2.0, 3.0, Float.parse("#{i}.0") |> elem(0)])
        end

      assert {:ok, %{success: 5, errors: 0}} = Collection.insert(coll, docs)

      pks = Enum.map(1..5, &"batch-#{&1}")
      assert {:ok, fetched} = Collection.fetch(coll, pks)
      assert length(fetched) == 5
    end
  end

  describe "insert_with_results" do
    setup [:create_collection]

    test "returns per-doc result codes", %{collection: coll} do
      doc = build_doc("res-1", [1.0, 2.0, 3.0, 4.0])

      assert {:ok, results} = Collection.insert_with_results(coll, doc)
      assert is_list(results)
      assert [%{code: :ok}] = results
    end
  end

  describe "update + fetch" do
    setup [:create_collection]

    test "updates title and fetch reflects change", %{collection: coll} do
      doc = build_doc("upd-1", [1.0, 2.0, 3.0, 4.0], "Original")
      {:ok, _} = Collection.insert(coll, doc)

      updated = build_doc("upd-1", [1.0, 2.0, 3.0, 4.0], "Updated")
      assert {:ok, %{success: 1, errors: 0}} = Collection.update(coll, updated)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["upd-1"])
      assert {"title", {:string, "Updated"}} in Enum.to_list(fetched.fields)
    end
  end

  describe "upsert" do
    setup [:create_collection]

    test "inserts new and updates existing", %{collection: coll} do
      doc1 = build_doc("ups-1", [1.0, 2.0, 3.0, 4.0], "First")
      {:ok, _} = Collection.insert(coll, doc1)

      updated1 = build_doc("ups-1", [1.0, 2.0, 3.0, 4.0], "FirstUpdated")
      new2 = build_doc("ups-2", [5.0, 6.0, 7.0, 8.0], "Second")
      assert {:ok, %{success: 2, errors: 0}} = Collection.upsert(coll, [updated1, new2])

      assert {:ok, fetched} = Collection.fetch(coll, ["ups-1", "ups-2"])
      assert length(fetched) == 2

      ups1 = Enum.find(fetched, &(&1.pk == "ups-1"))
      assert {"title", {:string, "FirstUpdated"}} in Enum.to_list(ups1.fields)
    end
  end

  describe "delete by pk" do
    setup [:create_collection]

    test "deletes a doc and fetch returns empty", %{collection: coll} do
      doc = build_doc("del-1", [1.0, 2.0, 3.0, 4.0])
      {:ok, _} = Collection.insert(coll, doc)

      assert {:ok, %{success: 1, errors: 0}} = Collection.delete(coll, ["del-1"])

      assert {:ok, []} = Collection.fetch(coll, ["del-1"])
    end
  end

  describe "delete_with_results" do
    setup [:create_collection]

    test "returns per-pk result list", %{collection: coll} do
      doc = build_doc("delr-1", [1.0, 2.0, 3.0, 4.0])
      {:ok, _} = Collection.insert(coll, doc)

      assert {:ok, results} = Collection.delete_with_results(coll, ["delr-1"])
      assert is_list(results)
      assert [%{code: :ok}] = results
    end
  end

  describe "delete_by_filter" do
    setup [:create_collection]

    test "deletes docs matching filter", %{collection: coll} do
      doc1 = build_doc("filt-1", [1.0, 2.0, 3.0, 4.0], "keep")
      doc2 = build_doc("filt-2", [5.0, 6.0, 7.0, 8.0], "remove")
      {:ok, _} = Collection.insert(coll, [doc1, doc2])

      assert :ok = Collection.delete_by_filter(coll, "title = 'remove'")

      assert {:ok, remaining} = Collection.fetch(coll, ["filt-1", "filt-2"])
      remaining_pks = Enum.map(remaining, & &1.pk)
      assert "filt-1" in remaining_pks
      refute "filt-2" in remaining_pks
    end
  end

  describe "fetch non-existent pk" do
    setup [:create_collection]

    test "returns empty list", %{collection: coll} do
      assert {:ok, []} = Collection.fetch(coll, ["nonexistent"])
    end
  end

  describe "error paths" do
    test "insert on closed collection returns error", %{test_dir: test_dir} do
      path = Path.join(test_dir, "closed_coll")
      {:ok, coll} = Collection.create(path, test_schema())
      :ok = Collection.close(coll)

      doc = build_doc("err-1", [1.0, 2.0, 3.0, 4.0])
      assert {:error, %Zvex.Error.Invalid.FailedPrecondition{}} = Collection.insert(coll, doc)
    end
  end

  describe "bang variants" do
    setup [:create_collection]

    test "insert! returns result map directly", %{collection: coll} do
      doc = build_doc("bang-1", [1.0, 2.0, 3.0, 4.0])
      assert %{success: 1, errors: 0} = Collection.insert!(coll, doc)
    end

    test "fetch! returns docs directly", %{collection: coll} do
      doc = build_doc("bang-2", [1.0, 2.0, 3.0, 4.0], "BangTest")
      Collection.insert!(coll, doc)

      assert [%Document{pk: "bang-2"}] = Collection.fetch!(coll, ["bang-2"])
    end

    test "insert_with_results! returns results directly", %{collection: coll} do
      doc = build_doc("bangr-1", [1.0, 2.0, 3.0, 4.0])
      assert [%{code: :ok}] = Collection.insert_with_results!(coll, doc)
    end

    test "update! returns result map directly", %{collection: coll} do
      doc = build_doc("bangu-1", [1.0, 2.0, 3.0, 4.0])
      Collection.insert!(coll, doc)

      updated = build_doc("bangu-1", [1.0, 2.0, 3.0, 4.0], "Updated")
      assert %{success: 1, errors: 0} = Collection.update!(coll, updated)
    end

    test "upsert! returns result map directly", %{collection: coll} do
      doc = build_doc("bangups-1", [1.0, 2.0, 3.0, 4.0])
      assert %{success: 1, errors: 0} = Collection.upsert!(coll, doc)
    end

    test "delete! returns result map directly", %{collection: coll} do
      doc = build_doc("bangd-1", [1.0, 2.0, 3.0, 4.0])
      Collection.insert!(coll, doc)

      assert %{success: 1, errors: 0} = Collection.delete!(coll, ["bangd-1"])
    end

    test "delete_by_filter! returns :ok", %{collection: coll} do
      doc = build_doc("bangf-1", [1.0, 2.0, 3.0, 4.0], "test")
      Collection.insert!(coll, doc)

      assert :ok = Collection.delete_by_filter!(coll, "title = 'test'")
    end
  end

  describe "sparse vector round-trip" do
    defp sparse_schema do
      Schema.new("sparse_collection")
      |> Schema.add_field("id", :string, primary_key: true)
      |> Schema.add_field("sparse_emb", :sparse_vector_fp32, dimension: 1000)
    end

    defp sparse_fp16_schema do
      Schema.new("sparse_fp16_collection")
      |> Schema.add_field("id", :string, primary_key: true)
      |> Schema.add_field("sparse_emb", :sparse_vector_fp16, dimension: 1000)
    end

    defp mixed_schema do
      Schema.new("mixed_collection")
      |> Schema.add_field("id", :string, primary_key: true)
      |> Schema.add_field("dense_emb", :vector_fp32, dimension: 4)
      |> Schema.add_field("sparse_emb", :sparse_vector_fp32, dimension: 1000)
    end

    defp create_sparse_collection(%{test_dir: test_dir}) do
      path = Path.join(test_dir, "sparse_coll")
      {:ok, coll} = Collection.create(path, sparse_schema())
      on_exit(fn -> Collection.close(coll) end)
      %{collection: coll}
    end

    defp create_sparse_fp16_collection(%{test_dir: test_dir}) do
      path = Path.join(test_dir, "sparse_fp16_coll")
      {:ok, coll} = Collection.create(path, sparse_fp16_schema())
      on_exit(fn -> Collection.close(coll) end)
      %{collection: coll}
    end

    defp create_mixed_collection(%{test_dir: test_dir}) do
      path = Path.join(test_dir, "mixed_coll")
      {:ok, coll} = Collection.create(path, mixed_schema())
      on_exit(fn -> Collection.close(coll) end)
      %{collection: coll}
    end

    @tag :sparse
    test "sparse_vector_fp32 insert and fetch round-trip", %{test_dir: test_dir} do
      %{collection: coll} = create_sparse_collection(%{test_dir: test_dir})

      indices = [0, 5, 10, 100]
      values = [1.0, 2.5, -3.0, 0.5]
      sparse_vec = Vector.from_sparse(indices, values, :sparse_fp32)

      doc =
        Document.new()
        |> Document.put_pk("sparse-1")
        |> Document.put("id", "sparse-1")
        |> Document.put("sparse_emb", sparse_vec)

      assert {:ok, %{success: 1, errors: 0}} = Collection.insert(coll, doc)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["sparse-1"])
      assert %Document{pk: "sparse-1"} = fetched

      assert {"sparse_emb", {:sparse_vector_fp32, fetched_data}} =
               Enum.find(fetched.fields, fn {name, _} -> name == "sparse_emb" end)

      fetched_vec = %Vector{type: :sparse_vector_fp32, data: fetched_data}
      {fetched_indices, fetched_values} = Vector.to_sparse(fetched_vec)

      assert fetched_indices == indices

      Enum.zip(values, fetched_values)
      |> Enum.each(fn {expected, actual} ->
        assert_in_delta expected, actual, 1.0e-6
      end)
    end

    @tag :sparse
    test "sparse_vector_fp16 insert and fetch round-trip", %{test_dir: test_dir} do
      %{collection: coll} = create_sparse_fp16_collection(%{test_dir: test_dir})

      indices = [1, 7, 42]
      values = [1.0, -0.5, 3.0]
      sparse_vec = Vector.from_sparse(indices, values, :sparse_fp16)

      doc =
        Document.new()
        |> Document.put_pk("sparse16-1")
        |> Document.put("id", "sparse16-1")
        |> Document.put("sparse_emb", sparse_vec)

      assert {:ok, %{success: 1, errors: 0}} = Collection.insert(coll, doc)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["sparse16-1"])
      assert %Document{pk: "sparse16-1"} = fetched

      assert {"sparse_emb", {:sparse_vector_fp16, fetched_data}} =
               Enum.find(fetched.fields, fn {name, _} -> name == "sparse_emb" end)

      fetched_vec = %Vector{type: :sparse_vector_fp16, data: fetched_data}
      {fetched_indices, fetched_values} = Vector.to_sparse(fetched_vec)

      assert fetched_indices == indices

      Enum.zip(values, fetched_values)
      |> Enum.each(fn {expected, actual} ->
        assert_in_delta expected, actual, 0.01
      end)
    end

    @tag :sparse
    test "doc with both dense and sparse vector fields", %{test_dir: test_dir} do
      %{collection: coll} = create_mixed_collection(%{test_dir: test_dir})

      dense_vec = Vector.from_list([1.0, 2.0, 3.0, 4.0], :fp32)
      sparse_vec = Vector.from_sparse([0, 3, 99], [0.1, 0.2, 0.3], :sparse_fp32)

      doc =
        Document.new()
        |> Document.put_pk("mixed-1")
        |> Document.put("id", "mixed-1")
        |> Document.put("dense_emb", dense_vec)
        |> Document.put("sparse_emb", sparse_vec)

      assert {:ok, %{success: 1, errors: 0}} = Collection.insert(coll, doc)

      assert {:ok, [fetched]} = Collection.fetch(coll, ["mixed-1"])
      assert %Document{pk: "mixed-1"} = fetched

      assert {"dense_emb", {:vector_fp32, _dense_data}} =
               Enum.find(fetched.fields, fn {name, _} -> name == "dense_emb" end)

      assert {"sparse_emb", {:sparse_vector_fp32, sparse_data}} =
               Enum.find(fetched.fields, fn {name, _} -> name == "sparse_emb" end)

      fetched_vec = %Vector{type: :sparse_vector_fp32, data: sparse_data}
      {fetched_indices, fetched_values} = Vector.to_sparse(fetched_vec)

      assert fetched_indices == [0, 3, 99]

      Enum.zip([0.1, 0.2, 0.3], fetched_values)
      |> Enum.each(fn {expected, actual} ->
        assert_in_delta expected, actual, 1.0e-6
      end)
    end
  end
end
