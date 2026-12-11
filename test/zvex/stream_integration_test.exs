defmodule Zvex.StreamIntegrationTest do
  use ExUnit.Case, async: false

  import Zvex.TestDir

  alias Zvex.Collection
  alias Zvex.Collection.Schema
  alias Zvex.Document
  alias Zvex.Native
  alias Zvex.Vector

  setup_all do
    Zvex.initialize()
    on_exit(fn -> if Zvex.initialized?(), do: Zvex.shutdown() end)
    :ok
  end

  setup :create_test_dir
  setup :create_collection

  @seeded Enum.map(0..9, &"#{&1}")
  @all %{output_fields: [], include_vector: false}

  defp schema do
    Schema.new("stream_test")
    |> Schema.add_field("id", :string, primary_key: true)
    |> Schema.add_field("title", :string)
    |> Schema.add_field("n", :int64)
    |> Schema.add_field("dense", :vector_fp32, dimension: 4, index: [type: :hnsw, metric: :l2])
  end

  defp create_collection(%{test_dir: test_dir}) do
    path = Path.join(test_dir, "coll")
    coll = new_collection(path)
    %{collection: coll, path: path}
  end

  defp new_collection(path) do
    {:ok, coll} = Collection.create(path, schema())
    seed(coll, 0..9)
    coll
  end

  defp seed(coll, range) do
    docs =
      for i <- range do
        Document.new()
        |> Document.put_pk("#{i}")
        |> Document.put("id", "#{i}")
        |> Document.put("title", "title #{i}")
        |> Document.put("n", i)
        |> Document.put("dense", Vector.from_list(List.duplicate(i * 1.0, 4), :fp32))
      end

    count = Enum.count(range)
    assert {:ok, %{success: ^count}} = Collection.insert(coll, docs)
    assert :ok = Collection.flush(coll)
  end

  defp open!(coll, opts \\ @all) do
    assert {:ok, iter} = Native.collection_iterator_open(coll.ref, opts)
    iter
  end

  # Drains the iterator in batches of `size`, returning the batches in order.
  defp drain(iter, size) do
    case Native.iterator_next(iter, size) do
      {:ok, []} -> []
      {:ok, docs} -> [docs | drain(iter, size)]
    end
  end

  defp pks(batches), do: batches |> List.flatten() |> Enum.map(& &1.pk)

  describe "native iterator" do
    test "drains all docs", %{collection: coll} do
      iter = open!(coll)
      batches = drain(iter, 3)

      assert Enum.all?(batches, &(length(&1) in 1..3))
      assert Enum.sort(pks(batches)) == Enum.sort(@seeded)

      doc = batches |> hd() |> hd() |> Document.from_native_map()
      assert %{"title" => {:string, "title " <> _}, "n" => {:int64, _}} = doc.fields
      refute Map.has_key?(doc.fields, "dense")

      assert :ok = Native.iterator_close(iter)
    end

    test "next after close and double close", %{collection: coll} do
      iter = open!(coll)
      assert :ok = Native.iterator_close(iter)
      assert {:error, {:failed_precondition, _}} = Native.iterator_next(iter, 1)
      assert :ok = Native.iterator_close(iter)
    end

    test "invalid arguments", %{collection: coll} do
      iter = open!(coll)
      assert {:error, {:invalid_argument, _}} = Native.iterator_next(iter, 0)
      assert {:error, {:invalid_argument, _}} = Native.iterator_next(coll.ref, 1)
      assert {:error, {:invalid_argument, _}} = Native.iterator_close(coll.ref)
      assert :ok = Native.iterator_close(iter)
    end

    test "snapshot excludes later writes", %{collection: coll} do
      iter = open!(coll)
      seed(coll, 10..14)

      assert Enum.sort(pks(drain(iter, 4))) == Enum.sort(@seeded)
      assert :ok = Native.iterator_close(iter)
    end

    test "output_fields errors", %{collection: coll} do
      for fields <- [["nope"], ["dense"], ["title", "title"]] do
        assert {:error, {:invalid_argument, _}} =
                 Native.collection_iterator_open(coll.ref, %{@all | output_fields: fields})
      end
    end

    test "concurrent next", %{collection: coll} do
      iter = open!(coll)

      seen =
        1..4
        |> Enum.map(fn _ -> Task.async(fn -> pks(drain(iter, 2)) end) end)
        |> Task.await_many(10_000)
        |> List.flatten()

      assert Enum.sort(seen) == Enum.sort(@seeded)
      assert :ok = Native.iterator_close(iter)
    end

    test "iterator keeps the collection alive", %{test_dir: test_dir} do
      parent = self()

      {pid, ref} =
        spawn_monitor(fn ->
          coll = new_collection(Path.join(test_dir, "owned"))
          send(parent, {:iter, open!(coll)})
        end)

      assert_receive {:iter, iter}, 5_000
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000
      :erlang.garbage_collect()

      assert Enum.sort(pks(drain(iter, 4))) == Enum.sort(@seeded)
      assert :ok = Native.iterator_close(iter)
    end

    test "concurrent close vs iterator open do not crash or hang", %{collection: coll} do
      tasks =
        for i <- 1..50 do
          Task.async(fn ->
            if rem(i, 5) == 0 do
              Native.collection_close(coll.ref)
            else
              case Native.collection_iterator_open(coll.ref, @all) do
                {:ok, iter} ->
                  {:drained, pks(drain(iter, 5)), Native.iterator_close(iter)}

                {:error, {:failed_precondition, _}} = err ->
                  err
              end
            end
          end)
        end

      results = Task.await_many(tasks, 10_000)
      assert length(results) == 50

      for {:drained, seen, closed} <- results do
        assert Enum.sort(seen) == Enum.sort(@seeded)
        assert closed == :ok
      end
    end
  end

  describe "close and drop with open iterators" do
    test "close refuses while an iterator is open", %{collection: coll, path: path} do
      iter = open!(coll)

      assert {:error, %Zvex.Error.Invalid.FailedPrecondition{}} = Collection.close(coll)
      assert {:error, _} = Collection.create_index(coll, "dense", type: :hnsw, metric: :cosine)
      assert {:error, _} = Collection.optimize(coll)
      assert {:error, _} = Collection.drop(coll)
      assert File.dir?(path)

      assert :ok = Native.iterator_close(iter)
      assert :ok = Collection.close(coll)
    end

    test "dead owner releases the iterator", %{collection: coll} do
      {pid, ref} = spawn_monitor(fn -> open!(coll) end)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000

      assert :ok = close_eventually(coll, 20)
    end
  end

  defp close_eventually(coll, 0), do: Collection.close(coll)

  defp close_eventually(coll, tries) do
    case Collection.close(coll) do
      :ok ->
        :ok

      {:error, _} ->
        Process.sleep(50)
        close_eventually(coll, tries - 1)
    end
  end
end
