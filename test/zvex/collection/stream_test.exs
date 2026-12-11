defmodule Zvex.Collection.StreamTest do
  use ExUnit.Case, async: true

  alias Zvex.Collection

  defp coll, do: %Collection{ref: make_ref(), path: "x"}

  test "is lazy" do
    assert Enumerable.impl_for(Collection.stream!(coll()))
  end

  test "rejects invalid options" do
    for opts <- [
          [nope: 1],
          [output_fields: "title"],
          [output_fields: [:title]],
          [include_vector: 1],
          [batch_size: 0],
          [batch_size: -1],
          [batch_size: 1.5]
        ] do
      assert_raise ArgumentError, fn -> Collection.stream!(coll(), opts) end
    end
  end
end
