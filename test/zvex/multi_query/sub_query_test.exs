defmodule Zvex.MultiQuery.SubQueryTest do
  use ExUnit.Case, async: true

  alias Zvex.MultiQuery.SubQuery
  alias Zvex.Vector

  describe "match/2, query_string/2, fts/2" do
    test "build text sub-queries without a vector" do
      assert %SubQuery{field: "content", vector: nil, fts: {:match, "a b"}} =
               SubQuery.match("content", "a b")

      assert %SubQuery{vector: nil, fts: {:query_string, "+a"}} =
               SubQuery.query_string("content", "+a")
    end

    test "fts/2 sets the params slot" do
      sub = SubQuery.match("content", "a") |> SubQuery.fts(default_operator: :and)
      assert sub.params == {:fts, [default_operator: :and]}
    end
  end

  describe "new/2" do
    test "list becomes fp32 dense vector" do
      sub = SubQuery.new("f", [1.0, 2.0])

      assert sub.field == "f"
      assert sub.vector == {:dense, <<1.0::little-float-32, 2.0::little-float-32>>}
    end

    test "dense Vector stores its data" do
      vec = Vector.from_list([1.0, 2.0], :fp16)
      assert SubQuery.new("f", vec).vector == {:dense, vec.data}
    end

    test "sparse fp32 packs indices and values" do
      vec = Vector.from_sparse([3, 17], [0.5, 0.25], :sparse_fp32)

      assert SubQuery.new("f", vec).vector ==
               {:sparse, <<3::unsigned-little-32, 17::unsigned-little-32>>,
                <<0.5::little-float-32, 0.25::little-float-32>>}
    end

    test "sparse fp16 converts values to f32" do
      vec = Vector.from_sparse([1], [0.5], :sparse_fp16)

      assert SubQuery.new("f", vec).vector ==
               {:sparse, <<1::unsigned-little-32>>, <<0.5::little-float-32>>}
    end

    test "sparse fp32 keeps every value even when it is not finite" do
      vec = Vector.from_sparse([3, 17], [1.0e40, 0.25], :sparse_fp32)
      {:sparse, idx, vals} = SubQuery.new("f", vec).vector

      assert byte_size(idx) == 8
      assert byte_size(vals) == 8
    end

    test "sparse fp16 with non-finite values raises ArgumentError" do
      vec = Vector.from_sparse([1], [70_000.0], :sparse_fp16)
      assert_raise ArgumentError, ~r/non-finite/, fn -> SubQuery.new("f", vec) end
    end

    test "defaults to 10 candidates and no params" do
      sub = SubQuery.new("f", [1.0])
      assert sub.num_candidates == 10
      assert sub.params == nil
    end
  end

  describe "num_candidates/2" do
    test "sets the candidate count" do
      assert %SubQuery{num_candidates: 50} =
               SubQuery.new("f", [1.0]) |> SubQuery.num_candidates(50)
    end
  end

  describe "hnsw/2, ivf/2, flat/2" do
    test "store params tuples" do
      sub = SubQuery.new("f", [1.0])
      assert SubQuery.hnsw(sub, ef: 100).params == {:hnsw, [ef: 100]}
      assert SubQuery.ivf(sub, nprobe: 8).params == {:ivf, [nprobe: 8]}
      assert SubQuery.flat(sub).params == {:flat, []}
    end

    test "last params wins" do
      sub = SubQuery.new("f", [1.0]) |> SubQuery.hnsw(ef: 100) |> SubQuery.ivf(nprobe: 8)
      assert sub.params == {:ivf, [nprobe: 8]}
    end
  end

  describe "ivf_rabitq/2, vamana/2, diskann/2" do
    test "store params tuples" do
      sub = SubQuery.new("f", [1.0])
      assert SubQuery.ivf_rabitq(sub, nprobe: 4).params == {:ivf_rabitq, [nprobe: 4]}
      assert SubQuery.vamana(sub, ef_search: 64).params == {:vamana, [ef_search: 64]}
      assert SubQuery.diskann(sub).params == {:diskann, []}
    end
  end

  describe "inspect" do
    test "inspect of a text sub-query shows the fts text" do
      assert inspect(SubQuery.match("content", "hello")) =~ ~s(fts: {:match, "hello"})
    end

    test "inspect shows field and vector size" do
      dense = inspect(SubQuery.new("emb", [1.0, 2.0, 3.0, 4.0]))
      assert dense =~ ~s(field: "emb")
      assert dense =~ "vector: <16 bytes>"

      sparse = inspect(SubQuery.new("sp", Vector.from_sparse([1, 2], [1.0, 2.0], :sparse_fp32)))
      assert sparse =~ "vector: <sparse, 2 entries>"
    end
  end
end
