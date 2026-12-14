defmodule Zvex.ConfigTest do
  use ExUnit.Case, async: true

  alias Zvex.Config

  describe "new/0" do
    test "returns struct with all nil fields" do
      config = Config.new()
      assert %Config{} = config
      assert is_nil(config.memory_limit)
      assert is_nil(config.query_threads)
      assert is_nil(config.optimize_threads)
      assert is_nil(config.invert_to_forward_scan_ratio)
      assert is_nil(config.brute_force_by_keys_ratio)
      assert is_nil(config.log)
    end
  end

  describe "builder functions" do
    test "memory_limit/2 sets the field" do
      config = Config.new() |> Config.memory_limit(1024)
      assert config.memory_limit == 1024
    end

    test "query_threads/2 sets the field" do
      config = Config.new() |> Config.query_threads(4)
      assert config.query_threads == 4
    end

    test "optimize_threads/2 sets the field" do
      config = Config.new() |> Config.optimize_threads(2)
      assert config.optimize_threads == 2
    end

    test "invert_to_forward_scan_ratio/2 sets the field" do
      config = Config.new() |> Config.invert_to_forward_scan_ratio(0.5)
      assert config.invert_to_forward_scan_ratio == 0.5
    end

    test "brute_force_by_keys_ratio/2 sets the field" do
      config = Config.new() |> Config.brute_force_by_keys_ratio(0.1)
      assert config.brute_force_by_keys_ratio == 0.1
    end

    test "log/3 sets console config" do
      config = Config.new() |> Config.log(:console, level: :warn)
      assert config.log == {:console, %{level: :warn}}
    end

    test "file logging uses zvec defaults and accepts overrides" do
      config = Config.new() |> Config.log(:file)
      assert {:ok, ^config} = Config.validate(config)

      assert Config.to_native_map(config).log == %{
               type: :file,
               level: :warn,
               dir: "./logs",
               basename: "zvec.log",
               file_size: 2048,
               overdue_days: 7
             }

      opts = [level: :debug, dir: "log", basename: "app", file_size: 129, overdue_days: 1]
      custom = Config.log(config, :file, opts)
      assert {:ok, ^custom} = Config.validate(custom)
      assert Config.to_native_map(custom).log == Map.new([type: :file] ++ opts)
    end

    test "log/3 called twice replaces previous config" do
      config =
        Config.new()
        |> Config.log(:console, level: :warn)
        |> Config.log(:console, level: :error)

      assert {:console, %{level: :error}} = config.log
    end

    test "full pipeline builds config" do
      config =
        Config.new()
        |> Config.memory_limit(1_073_741_824)
        |> Config.query_threads(4)
        |> Config.optimize_threads(2)
        |> Config.invert_to_forward_scan_ratio(0.5)
        |> Config.brute_force_by_keys_ratio(0.1)
        |> Config.log(:console, level: :warn)

      assert config.memory_limit == 1_073_741_824
      assert config.query_threads == 4
      assert config.optimize_threads == 2
      assert config.invert_to_forward_scan_ratio == 0.5
      assert config.brute_force_by_keys_ratio == 0.1
      assert config.log == {:console, %{level: :warn}}
    end
  end

  describe "validate/1" do
    test "accepts all-nil config" do
      assert {:ok, %Config{}} = Config.new() |> Config.validate()
    end

    test "accepts valid config with all fields set" do
      config =
        Config.new()
        |> Config.memory_limit(1024)
        |> Config.query_threads(4)
        |> Config.log(:console, level: :debug)

      assert {:ok, ^config} = Config.validate(config)
    end

    test "rejects negative memory_limit" do
      config = Config.new() |> Config.memory_limit(-1)
      assert {:error, %Zvex.Error.Invalid.Argument{}} = Config.validate(config)
    end

    test "rejects negative ratio" do
      config = Config.new() |> Config.invert_to_forward_scan_ratio(-0.5)
      assert {:error, %Zvex.Error.Invalid.Argument{}} = Config.validate(config)
    end

    test "fts_brute_force_by_keys_ratio/2 is validated and reaches the native map" do
      config = Config.new() |> Config.fts_brute_force_by_keys_ratio(0.2)
      assert {:ok, _} = Config.validate(config)
      assert Config.to_native_map(config) == %{fts_brute_force_by_keys_ratio: 0.2}

      for bad <- [-0.1, 1.5, 1] do
        config = Config.new() |> Config.fts_brute_force_by_keys_ratio(bad)
        assert {:error, %Zvex.Error.Invalid.Argument{}} = Config.validate(config)
      end
    end

    test "rejects invalid file options before native initialization" do
      for {key, value} <- [
            dir: "",
            dir: "log\0s",
            basename: "",
            basename: "app\0.log",
            basename: String.duplicate("x", 4096),
            file_size: 128,
            file_size: 4_294_967_296,
            overdue_days: 0,
            overdue_days: 4_294_967_296,
            level: :bogus,
            file_sze: 512
          ] do
        config = Config.new() |> Config.log(:file, [{key, value}])
        assert {:error, %Zvex.Error.Invalid.Argument{}} = Config.validate(config)
      end
    end

    test "rejects invalid log level" do
      config = Config.new() |> Config.log(:console, level: :bogus)
      assert {:error, %Zvex.Error.Invalid.Argument{}} = Config.validate(config)
    end
  end

  describe "to_native_map/1" do
    test "strips nil fields" do
      native = Config.new() |> Config.to_native_map()
      assert native == %{}
    end

    test "keeps non-nil fields" do
      native =
        Config.new()
        |> Config.memory_limit(1024)
        |> Config.query_threads(4)
        |> Config.to_native_map()

      assert native == %{memory_limit: 1024, query_threads: 4}
    end

    test "converts console log tuple to map" do
      native =
        Config.new()
        |> Config.log(:console, level: :warn)
        |> Config.to_native_map()

      assert native.log == %{type: :console, level: :warn}
    end
  end
end
