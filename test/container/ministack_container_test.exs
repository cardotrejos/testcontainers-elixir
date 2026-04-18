# SPDX-License-Identifier: MIT
defmodule Testcontainers.Container.MinistackContainerTest do
  use ExUnit.Case, async: true

  import Testcontainers.ExUnit

  alias Testcontainers.ContainerBuilder
  alias Testcontainers.MinistackContainer

  describe "new/0" do
    test "creates a new MinistackContainer struct with default configurations" do
      config = MinistackContainer.new()

      assert config.image == "ministackorg/ministack"
      assert config.port == 4566
      assert config.wait_timeout == 60_000
      assert config.check_image == "ministackorg/ministack"
      assert config.region == nil
      assert config.reuse == false
      assert config.mount_docker_socket == false
    end
  end

  describe "with_image/2" do
    test "overrides the default image used for the MiniStack container" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_image(config, "ministackorg/ministack:latest")

      assert new_config.image == "ministackorg/ministack:latest"
    end

    test "raises if image is not a binary" do
      config = MinistackContainer.new()

      assert_raise FunctionClauseError, fn ->
        MinistackContainer.with_image(config, :ministack)
      end
    end
  end

  describe "with_port/2" do
    test "overrides the default gateway port used for the MiniStack container" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_port(config, 14566)

      assert new_config.port == 14566
    end

    test "raises if port is not an integer" do
      config = MinistackContainer.new()
      assert_raise FunctionClauseError, fn -> MinistackContainer.with_port(config, "14566") end
    end
  end

  describe "with_wait_timeout/2" do
    test "overrides the default wait timeout used for the MiniStack container" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_wait_timeout(config, 90_000)

      assert new_config.wait_timeout == 90_000
    end

    test "raises if timeout is not an integer" do
      config = MinistackContainer.new()

      assert_raise FunctionClauseError, fn ->
        MinistackContainer.with_wait_timeout(config, "90000")
      end
    end
  end

  describe "with_region/2" do
    test "sets MINISTACK_REGION for the MiniStack container" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_region(config, "eu-west-1")

      assert new_config.region == "eu-west-1"
    end

    test "raises if region is not a binary" do
      config = MinistackContainer.new()

      assert_raise FunctionClauseError, fn ->
        MinistackContainer.with_region(config, :eu_west_1)
      end
    end
  end

  describe "with_reuse/2" do
    test "sets reuse to true" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_reuse(config, true)

      assert new_config.reuse == true
    end

    test "raises if reuse is not boolean" do
      config = MinistackContainer.new()
      assert_raise FunctionClauseError, fn -> MinistackContainer.with_reuse(config, "true") end
    end
  end

  describe "with_check_image/2" do
    test "sets check_image regex" do
      config = MinistackContainer.new()
      regex = ~r/^ministackorg\/ministack/
      new_config = MinistackContainer.with_check_image(config, regex)

      assert new_config.check_image == regex
    end

    test "raises if check_image is not a regex or binary" do
      config = MinistackContainer.new()

      assert_raise FunctionClauseError, fn ->
        MinistackContainer.with_check_image(config, 1234)
      end
    end
  end

  describe "with_docker_socket/2" do
    test "enables docker socket mount for MiniStack real infrastructure mode" do
      config = MinistackContainer.new()
      new_config = MinistackContainer.with_docker_socket(config, true)

      assert new_config.mount_docker_socket == true
    end

    test "raises if docker socket flag is not boolean" do
      config = MinistackContainer.new()

      assert_raise FunctionClauseError, fn ->
        MinistackContainer.with_docker_socket(config, "yes")
      end
    end
  end

  describe "container build" do
    test "adds docker socket bind mount when enabled" do
      container =
        MinistackContainer.new()
        |> MinistackContainer.with_docker_socket(true)
        |> ContainerBuilder.build()

      assert Enum.any?(container.bind_mounts, fn mount ->
               mount.host_src == "/var/run/docker.sock" and
                 mount.container_dest == "/var/run/docker.sock" and
                 mount.options == "rw"
             end)
    end

    test "sets MINISTACK_REGION only when configured" do
      default_container = ContainerBuilder.build(MinistackContainer.new())
      assert default_container.environment[:MINISTACK_REGION] == nil

      custom_region_container =
        MinistackContainer.new()
        |> MinistackContainer.with_region("eu-west-1")
        |> ContainerBuilder.build()

      assert custom_region_container.environment[:MINISTACK_REGION] == "eu-west-1"
    end

    test "uses the configured gateway port in the built container" do
      container =
        MinistackContainer.new()
        |> MinistackContainer.with_port(14_566)
        |> ContainerBuilder.build()

      assert container.environment[:GATEWAY_PORT] == "14566"
      assert {14_566, nil} in container.exposed_ports
    end

    test "allows broader image checks for compatible alternative registries" do
      container =
        MinistackContainer.new()
        |> MinistackContainer.with_image("ghcr.io/ministackorg/ministack:latest")
        |> MinistackContainer.with_check_image("ministackorg/ministack")
        |> ContainerBuilder.build()

      assert container.image == "ghcr.io/ministackorg/ministack:latest"
      assert Regex.match?(container.check_image, container.image)
    end

    test "raises for incompatible images" do
      assert_raise ArgumentError, fn ->
        MinistackContainer.new()
        |> MinistackContainer.with_image("redis:7")
        |> ContainerBuilder.build()
      end
    end
  end

  describe "with default configuration" do
    container(:ministack, MinistackContainer.new())

    test "returns connection helpers compatible with ExAws", %{ministack: ministack} do
      conn_opts = MinistackContainer.connection_opts(ministack)
      port = MinistackContainer.port(ministack)
      host = Testcontainers.get_host(ministack)

      assert conn_opts[:scheme] == "http://"
      assert conn_opts[:host] == host
      assert conn_opts[:port] == port
      assert conn_opts[:region] == MinistackContainer.default_region()
      assert conn_opts[:access_key_id] == MinistackContainer.default_access_key_id()
      assert conn_opts[:secret_access_key] == MinistackContainer.default_secret_access_key()
      assert MinistackContainer.connection_url(ministack) == "http://#{host}:#{port}"
    end

    test "exposes the MiniStack health endpoint", %{ministack: ministack} do
      {:ok, response} =
        Tesla.get("#{MinistackContainer.connection_url(ministack)}/_ministack/health")

      assert response.status == 200
    end

    test "provides a ready-to-use MiniStack container for S3 operations", %{ministack: ministack} do
      conn_opts = MinistackContainer.connection_opts(ministack)
      bucket = "ministack-#{System.unique_integer([:positive])}"

      {:ok, _result} =
        ExAws.S3.put_bucket(bucket, "")
        |> ExAws.request(conn_opts)

      {:ok, %{body: %{buckets: buckets}}} =
        ExAws.S3.list_buckets()
        |> ExAws.request(conn_opts)

      assert Enum.any?(buckets, &(&1.name == bucket))
    end
  end

  describe "with custom configuration" do
    @custom_ministack MinistackContainer.new()
                      |> MinistackContainer.with_region("eu-west-1")

    container(:custom_ministack, @custom_ministack)

    test "supports S3 operations with a custom region", %{custom_ministack: ministack} do
      conn_opts = MinistackContainer.connection_opts(ministack)
      bucket = "ministack-custom-#{System.unique_integer([:positive])}"

      assert conn_opts[:region] == "eu-west-1"

      {:ok, response} =
        Tesla.get("#{MinistackContainer.connection_url(ministack)}/_ministack/health")

      assert response.status == 200

      {:ok, _result} =
        ExAws.S3.put_bucket(bucket, "")
        |> ExAws.request(conn_opts)

      {:ok, %{body: %{buckets: buckets}}} =
        ExAws.S3.list_buckets()
        |> ExAws.request(conn_opts)

      assert Enum.any?(buckets, &(&1.name == bucket))
    end
  end
end
