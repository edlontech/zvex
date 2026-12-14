defmodule Zvex.DocumentSerializationTest do
  use ExUnit.Case, async: false

  alias Zvex.{Document, Vector}

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  describe "serialize/1 and deserialize/1" do
    test "serialized metadata matches zvec's native operator codes" do
      for {op, code} <- [insert: 0, upsert: 1, update: 2, delete: 3] do
        doc = %{Document.new() | operator: op, score: -0.75, doc_id: 18_446_744_073_709_551_615}
        binary = Document.serialize!(doc)

        assert <<0::little-32, -0.75::float-little-32, 18_446_744_073_709_551_615::little-64,
                 ^code::little-32, 0::little-32>> = binary

        assert {:ok, ^doc} = Document.deserialize(binary)
      end
    end

    test "rejects invalid serialization metadata" do
      for {key, value} <- [
            doc_id: -1,
            doc_id: 18_446_744_073_709_551_616,
            score: 1.0e100,
            operator: :other
          ] do
        doc = Map.put(Document.new(), key, value)
        assert {:error, %Zvex.Error.Invalid.Argument{}} = Document.serialize(doc)
      end
    end

    test "round-trip with string and integer fields" do
      doc =
        Document.new()
        |> Document.put_pk("pk1")
        |> Document.put("name", "Alice")
        |> Document.put("age", 30)

      {:ok, binary} = Document.serialize(doc)
      assert is_binary(binary) and byte_size(binary) > 0

      {:ok, restored} = Document.deserialize(binary)
      assert restored.pk == "pk1"
      assert Document.to_map(restored)["name"] == "Alice"
      assert Document.to_map(restored)["age"] == 30
    end

    test "schema distinguishes numeric arrays from vectors with the same native representation" do
      schema =
        Zvex.Collection.Schema.new("numbers")
        |> Zvex.Collection.Schema.add_field("v", :vector_fp32, dimension: 2)
        |> Zvex.Collection.Schema.add_field("scores", :array_float)
        |> Zvex.Collection.Schema.add_field("ids", :array_uint64)
        |> Zvex.Collection.Schema.add_field("counts", :array_int32)
        |> Zvex.Collection.Schema.add_field("empty", :array_double)

      doc =
        Document.new()
        |> Document.put("v", Vector.from_list([1.5, 2.5], :fp32))
        |> Document.put("scores", [1.5, 2.5], :array_float)
        |> Document.put("ids", [0, 9_000_000_000], :array_uint64)
        |> Document.put("counts", [-2, 1], :array_int32)
        |> Document.put("empty", [], :array_double)

      binary = Document.serialize!(doc)
      assert {:ok, ^doc} = Document.deserialize(binary, schema)
      assert Document.deserialize!(binary, schema) == doc
      inferred = Document.deserialize!(binary)
      assert inferred.fields["counts"] == {:array_int32, [-2, 1]}
      assert inferred.fields["v"] == doc.fields["v"]
      assert inferred.fields["scores"] == doc.fields["v"]
      assert inferred.fields["empty"] == {:vector_fp64, <<>>}
    end

    test "rejects malformed or out-of-range numeric arrays" do
      for {type, values} <- [
            array_uint32: [-1],
            array_int32: [2_147_483_648],
            array_int64: [1.5],
            array_uint64: [18_446_744_073_709_551_616],
            array_double: [nil],
            array_float: [1.0e100],
            array_double: [1 | 2],
            array_int32: <<1>>
          ] do
        doc = Document.put(Document.new(), "values", values, type)
        assert {:error, %Zvex.Error.Invalid.Argument{}} = Document.serialize(doc)
      end
    end

    test "round-trips string lists including empty strings and empty lists" do
      doc =
        Document.new()
        |> Document.put("tags", ["a", "", "café", "a"], :array_string)
        |> Document.put("empty", [], :array_string)

      assert {:ok, binary} = Document.serialize(doc)
      assert {:ok, ^doc} = Document.deserialize(binary)
    end

    test "rejects malformed string arrays rather than splitting or truncating them" do
      for value <- [["a\0b"], ["a", 1], ["a" | "b"], "raw"] do
        doc = Document.put(Document.new(), "tags", value, :array_string)
        assert {:error, %Zvex.Error.Invalid.Argument{}} = Document.serialize(doc)
      end
    end

    test "round-trip with float and boolean fields" do
      doc =
        Document.new()
        |> Document.put_pk("pk2")
        |> Document.put("score", 0.95, :float)
        |> Document.put("active", true)

      {:ok, binary} = Document.serialize(doc)
      {:ok, restored} = Document.deserialize(binary)
      assert_in_delta Document.to_map(restored)["score"], 0.95, 0.001
      assert Document.to_map(restored)["active"] == true
    end

    test "round-trip with vector_fp32 field" do
      vec = Vector.from_list([1.0, 2.0, 3.0], :fp32)

      doc =
        Document.new()
        |> Document.put_pk("pk3")
        |> Document.put("embedding", vec)

      {:ok, binary} = Document.serialize(doc)
      {:ok, restored} = Document.deserialize(binary)
      assert restored.pk == "pk3"
    end

    test "round-trip with sparse_vector_fp32 field" do
      sparse = Vector.from_sparse([0, 5, 12], [1.5, -2.5, 3.5], :sparse_fp32)

      doc =
        Document.new()
        |> Document.put_pk("pk4")
        |> Document.put("sparse", sparse)

      {:ok, binary} = Document.serialize(doc)
      {:ok, restored} = Document.deserialize(binary)
      assert restored.pk == "pk4"
    end

    test "deserialize with garbage binary returns error" do
      assert {:error, _} = Document.deserialize(<<0, 1, 2, 3, 255, 254>>)
    end

    test "bang variants work" do
      doc = Document.new() |> Document.put_pk("pk5") |> Document.put("x", 1)
      binary = Document.serialize!(doc)
      restored = Document.deserialize!(binary)
      assert restored.pk == "pk5"
    end
  end

  describe "memory_usage/1" do
    test "returns positive integer for non-empty doc" do
      doc =
        Document.new()
        |> Document.put_pk("pk1")
        |> Document.put("name", "test")
        |> Document.put("embedding", Vector.from_list([1.0, 2.0, 3.0], :fp32))

      {:ok, usage} = Document.memory_usage(doc)
      assert is_integer(usage) and usage > 0
    end

    test "bang variant works" do
      doc = Document.new() |> Document.put("x", 1)
      usage = Document.memory_usage!(doc)
      assert is_integer(usage) and usage > 0
    end
  end

  describe "detail_string/1" do
    test "returns non-empty string with field info" do
      doc =
        Document.new()
        |> Document.put_pk("pk1")
        |> Document.put("name", "test")

      {:ok, detail} = Document.detail_string(doc)
      assert is_binary(detail) and byte_size(detail) > 0
    end

    test "bang variant works" do
      doc = Document.new() |> Document.put("x", 1)
      detail = Document.detail_string!(doc)
      assert is_binary(detail)
    end
  end
end
