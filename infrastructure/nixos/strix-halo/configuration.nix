{ config, pkgs, lib, gufo, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  networking.hostName = "strix-halo";

  sops.defaultSopsFile = ./secrets/secrets.sops.yaml;
  sops.age.keyFile = "/var/lib/sops-age/keys.txt";
  sops.secrets.hf_token = {};

  # Disk layout (nixos-anywhere requires disko for automated partitioning)
  # NOTE: We are using a very basic single-ext4 partition scheme for your single drive.
  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = "/dev/nvme0n1"; # Adjust if your drive name is different
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "512M";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
              };
            };
            root = {
              size = "100%";
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
              };
            };
          };
        };
      };
    };
  };

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Enable swap safety net
  zramSwap.enable = true;
  swapDevices = [ { device = "/var/lib/swapfile"; size = 32768; } ];

  # High-performance CPU frequency governor for low-latency prefill & decode
  powerManagement.cpuFreqGovernor = "performance";

  # Prevent headless AI server from entering sleep/suspend or responding to power button
  systemd.targets.sleep.enable = false;
  systemd.targets.suspend.enable = false;
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;
  services.logind.settings.Login = {
    HandlePowerKey = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
    HandleLidSwitch = "ignore";
  };

  # --- STRIX HALO VRAM HACKS ---
  # These kernel arguments force the AMD APU to pin UMA memory as dedicated VRAM for AI workloads.
  boot.kernelParams = [
    "amd_iommu=off"
    "amdgpu.gttsize=114688"
    "mitigations=off"
    "ttm.pages_limit=32505856"
    "amdgpu.vm_update_mode=0"
    "amdgpu.noretry=0"
    "amdgpu.sg_display=0"
  ];

  # Upgrade to the absolute latest Linux kernel for Strix Halo / RDNA 3.5 support
  boot.kernelPackages = pkgs.linuxPackages_latest;
  hardware.enableRedistributableFirmware = true;

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;

  services.prometheus.exporters.node = {
    enable = true;
    enabledCollectors = [ "hwmon" ];
    listenAddress = "0.0.0.0";
    port = 9100;
  };

  # SMART for this host's own NVMe. Nothing was ever alerting on it: node_exporter's hwmon
  # collector reports board sensors, not the drive's wear, spare-reserve or media errors.
  #
  # Scraped directly by the cluster, the same way pve's is
  # (kubernetes/apps/observability/exporters/smartctl-exporter/app/scrapeconfig.yaml), rather than
  # pushed through the Alloy agent below. Deliberate: the push path puts two hops and a shared
  # remote-write queue between the drive and the alert, and `up` on that path reports the agent's
  # opinion rather than the cluster's. A direct scrape makes "the exporter is up but its data never
  # arrived" impossible, which is the exact failure a disk-health alert must not have.
  #
  # The device list is explicit rather than autodiscovered because zram0 (swap) and sr0
  # (the optical drive) answer SMART queries with errors, which would arrive as drives that
  # always fail their health check. Listing devices also disables the exporter's periodic
  # rescan, which is the right trade here: a disk added later must be added below, and
  # SmartDeviceNotReporting catches the gap if that is forgotten.
  services.prometheus.exporters.smartctl = {
    enable = true;
    listenAddress = "0.0.0.0";
    port = 9633;
    devices = [ "/dev/nvme0" ]; # WD Blue SN5100 2TB - the only real disk on this host
  };

  # 9633 (SMART) and 9798 (WAN speedtest) join 9100 here: all three are read-only metrics
  # endpoints on the same trusted LAN the cluster already probes this host's inference ports on,
  # and the cluster's Prometheus is the only thing that needs them.
  networking.firewall.allowedTCPPorts = [ 9100 8000 8081 8188 8732 8741 8742 8743 8744 8745 8746 9633 9798 ];
  
  # Ensure your personal SSH key is authorized so you can log in after installation!
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDhjmuxHcocxOOqj1bnhxsS0WFEhfChQccmdyIISTt4kw2kGFIbm9jzrcEsOr+ZdvLaBErWgWy3k8tkU3SBLKos4Bi35NGTjupvL60vADo6nxj15UYcohhS4JO3ggUiVkCXlQKmtHtdIYeIYTsU32pcHoMXVq7UMzPyVplMy2cpJLOJe0vEu/gm+Wq79KGgshnWL1RAgUgfp6aNEsmmFeyL+zJ0jCpjMdNphx8yo+1Kjh07gRi1jcOoeBO7SwGqotySVXd8kYj+qREQc7QeXFTg/Gy1fMct+htdBPy2lCc/ftS9qRCi1ADd55KCJmUUpt1x3W+5xFUWlSZlJwqNeGgopXkjN5O3l9Nr5vrPj/NjMK5FXR2ljsAgkf/mY912CDdxlcvSvYHkyJky0l40/DGVvFCbMJ9vP7c7oDuNn4Bcp+1LG8Y1t9i2YS2L4qJVstFKsM+6aCdYDIu2Ed1B9oH72fyPfige1BGmBjUntBWdhw1pxwmGo2baFfNJEzi6eh8= icybu@LAPTOP-P75UTKU6"
  ];

  # Define the standard user account
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" ]; # Enable 'sudo' for the user
    openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDhjmuxHcocxOOqj1bnhxsS0WFEhfChQccmdyIISTt4kw2kGFIbm9jzrcEsOr+ZdvLaBErWgWy3k8tkU3SBLKos4Bi35NGTjupvL60vADo6nxj15UYcohhS4JO3ggUiVkCXlQKmtHtdIYeIYTsU32pcHoMXVq7UMzPyVplMy2cpJLOJe0vEu/gm+Wq79KGgshnWL1RAgUgfp6aNEsmmFeyL+zJ0jCpjMdNphx8yo+1Kjh07gRi1jcOoeBO7SwGqotySVXd8kYj+qREQc7QeXFTg/Gy1fMct+htdBPy2lCc/ftS9qRCi1ADd55KCJmUUpt1x3W+5xFUWlSZlJwqNeGgopXkjN5O3l9Nr5vrPj/NjMK5FXR2ljsAgkf/mY912CDdxlcvSvYHkyJky0l40/DGVvFCbMJ9vP7c7oDuNn4Bcp+1LG8Y1t9i2YS2L4qJVstFKsM+6aCdYDIu2Ed1B9oH72fyPfige1BGmBjUntBWdhw1pxwmGo2baFfNJEzi6eh8= icybu@LAPTOP-P75UTKU6"
    ];
  };
  system.stateVersion = "25.05";

  # --- ESSENTIAL SYSTEM PACKAGES ---
  environment.systemPackages = with pkgs; [
    # Hardware & GPU Telemetry
    lshw
    pciutils
    usbutils
    dmidecode
    smartmontools
    nvme-cli
    lm_sensors
    nvtopPackages.amd
    amdgpu_top

    # Process & Resource Monitoring
    btop
    htop
    iotop

    # Networking & Diagnostics
    curl
    wget
    git
    jq
    bind.dnsutils
    ethtool
    tcpdump

    # Terminal Utilities
    tmux
    vim
    tree
    fastfetch
    unzip
    age
  ];

  # --- GUFO INFERENCE SERVICES ---
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  virtualisation.oci-containers = {
    containers."qwen38-flash-next" = {
      image = "ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c";
      autoStart = false; # Managed on-demand by llama-swap.service on :8732
      ports = [ "8732:8080" ];
      volumes = [
        "/var/lib/strix-halo-models:/models"
      ];
      environment = {
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
      };
      cmd = [
        "gufo" "serve" "llm"
        "--host" "0.0.0.0"
        "--port" "8080"
        "--model" "/models/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf"
        "--mmproj" "/models/mmproj-BF16.gguf"
        "--served-model-name" "qwen3.8-flash-next"
        "--speculative" "dflash2"
        "--dflash-model" "/models/Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf"
        "--cache-ram-bytes" "4294967296"
        "--cache-disk" "/models/cache"
        "--cache-disk-bytes" "17179869184"
        "--context" "200000"
        "--sessions" "2"
        "--max-pending" "16"
        "--stall-timeout-ms" "90000"
      ];
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--ipc=host"
        "--ulimit=memlock=-1:-1"
      ];
    };

    # Qwen4 35B-A3B (Gufo 0.43.0 UD-Q8_K_XL + built-in MTP head in GGUF).
    # Stop podman-qwen38-flash-next before starting this container (combined weights exceed 128GB RAM).
    containers."qwen4-35b-a3b" = {
      image = "ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c";
      autoStart = false;
      ports = [ "8741:8080" ];
      volumes = [
        "/var/lib/strix-halo-models:/models"
      ];
      environment = {
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
      };
      cmd = [
        "gufo" "serve" "llm"
        "--host" "0.0.0.0"
        "--port" "8080"
        "--model" "/models/qwen4-35b-a3b/UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf"
        "--mmproj" "/models/qwen4-35b-a3b/mmproj-BF16.gguf"
        "--served-model-name" "qwen4-35b-a3b"
        "--speculative" "mtp"
        "--cache-ram-bytes" "17179869184"
        "--cache-disk" "/models/cache-q4"
        "--cache-disk-bytes" "17179869184"
        "--context" "200000"
        "--sessions" "4"
        "--max-pending" "16"
        "--stall-timeout-ms" "90000"
      ];
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--ipc=host"
        "--ulimit=memlock=-1:-1"
      ];
    };
    
#     containers."qwen27b" = {
#       image = "ghcr.io/gufo-org/toolboxes/gufo-runtime:0.9.1";
#       autoStart = false; # Set to true and set qwen38-flash-next to false when switching
#       ports = [ "8732:8080" ]; # Both use the same port, so only run one at a time!
#       volumes = [
#         "/var/lib/strix-halo-models:/models"
#       ];
#       environment = {
#         HSA_OVERRIDE_GFX_VERSION = "11.5.1";
#       };
#       cmd = [
#         "gufo" "serve" "llm"
#         "--host" "0.0.0.0"
#         "--port" "8080"
#         "--model" "/models/qwen3.8-27b/Qwen3.8-27B-UD-Q4_K_XL.gguf"
#         "--mmproj" "/models/qwen3.8-27b/mmproj-BF16.gguf"
#         "--speculative" "dflash2"
#         "--dflash-model" "/models/qwen3.8-27b/Qwen3.8-27B-DFlash2-Q4_K_M.gguf"
#         "--served-model-name" "qwen3.8-27b"
#         "--context" "131072"
#         "--sessions" "2"
#       ];
#       extraOptions = [
#         "--device=/dev/kfd"
#         "--device=/dev/dri"
#         "--group-add=keep-groups"
#         "--ipc=host"
#         "--ulimit=memlock=-1:-1"
#       ];
#     };

    containers."memini-embeddings" = {
      image = "ghcr.io/joryirving/llama-qwen4exp:b0f31f58-rocm-custom@sha256:e9f705a606a147836fab6667199e1443943542026b4091e3110bdfacdbac5048";
      autoStart = true;
      ports = [ "8743:8080" ];
      volumes = [
        "/var/lib/strix-halo-models:/models"
      ];
      environment = {
        LLAMA_ARG_MODEL = "/models/Qwen3-Embedding-0.6B-Q8_0.gguf";
        LLAMA_ARG_CTX_SIZE = "8192";
        LLAMA_ARG_N_GPU_LAYERS = "999";
        LLAMA_ARG_PORT = "8080";
        LLAMA_ARG_EMBEDDINGS = "true";
        LLAMA_ARG_ALIAS = "memini-embed";
      };
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--ipc=host"
        "--ulimit=memlock=-1:-1"
      ];
    };

    containers."memini-reranker" = {
      image = "ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c";
      autoStart = true;
      ports = [ "8744:8080" ];
      volumes = [
        "/var/lib/strix-halo-models:/models"
      ];
      environment = {
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
      };
      cmd = [
        "gufo" "serve" "rerank"
        "--host" "0.0.0.0"
        "--port" "8080"
        "--model" "/models/Qwen3-Reranker-0.6B"
        "--served-model-name" "memini-rerank"
      ];
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--ipc=host"
        "--ulimit=memlock=-1:-1"
      ];
    };

  };


  virtualisation.oci-containers = {
    backend = "podman";
    # containers."halogen" = {
    #   image = "ghcr.io/peonist-ai/halogen-flash-server:0.13.4";
    #   ports = [ "8731:8731" ];
    #   volumes = [
    #     "/var/lib/halogen-models:/models"
    #   ];
    #   environment = {
    #     HALOGEN_DOWNLOAD = "peonist-ai/halogen-qwen3.8-flash-next";
    #     HALOGEN_MAX_TOK = "16384";
    #     HALOGEN_KV_POOL_POSITIONS = "262144";
    #     HALOGEN_KV_SLOTS = "2";
    #   };
    #   extraOptions = [
    #     "--device=/dev/kfd"
    #     "--device=/dev/dri"
    #     "--group-add=keep-groups"
    #     "--ipc=host"
    #     "--ulimit=memlock=-1:-1"
    #   ];
    # };

    containers."whisper" = {
      image = "docker.io/kyuz0/amd-strix-halo-toolboxes:vulkan-radv@sha256:147aae684ca987745aa4ec21ae2143dddf9bcc221f041178d91679b3ea0021b8";
      ports = [ "8081:8080" ];
      volumes = [
        "/var/lib/whisper-cache:/cache"
      ];
      environment = {
        WHISPER_VERSION = "v1.8.4";
        WHISPER_MODEL_FILE = "ggml-large-v3-turbo-q8_0.bin";
        LD_LIBRARY_PATH = "/cache/bin/v1.8.4";
      };
      # We combine the Jory initContainer download logic and the main execution into a single shell entrypoint
      entrypoint = "bash";
      cmd = [
        "-c"
        ''
          set -euo pipefail
          cd /cache
          if [ ! -x "bin/''${WHISPER_VERSION}/whisper-server" ]; then
            curl -fsSL -o w.tgz "https://github.com/lemonade-sdk/whisper.cpp-rocm/releases/download/''${WHISPER_VERSION}/whisper-''${WHISPER_VERSION}-linux-vulkan-x86_64.tar.gz"
            python3 -c "import tarfile;tarfile.open('w.tgz').extractall('x')"
            mkdir -p "bin/''${WHISPER_VERSION}"
            mv x/whisper-*-linux-vulkan-x86_64/* "bin/''${WHISPER_VERSION}/"
            rm -rf x w.tgz
          fi
          if [ ! -s "''${WHISPER_MODEL_FILE}" ]; then
            curl -fsSL -o "''${WHISPER_MODEL_FILE}" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/''${WHISPER_MODEL_FILE}"
          fi
          exec /cache/bin/''${WHISPER_VERSION}/whisper-server --model "/cache/''${WHISPER_MODEL_FILE}" --host 0.0.0.0 --port 8080 --threads 4
        ''
      ];
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--security-opt=seccomp=unconfined"
      ];
    };

    containers."bluetts" = {
      image = "ghcr.io/joryirving/bluetts:3.0.1@sha256:4c995bcac5fb292b957a7f98357c9f9ced1ae282736d77d93dd57f2adde736f4";
      autoStart = true;
      ports = [ "8000:8000" ];
      environment = {
        BLUE_PROVIDERS = "CPUExecutionProvider";
        ORT_INTRA = "8";
        TZ = "Asia/Kuala_Lumpur";
      };
      extraOptions = [
        "--device=/dev/dri"
        "--group-add=keep-groups"
      ];
    };

    # containers."nemotron-3.5" = {
    #   image = "docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-6.4.4@sha256:1c655ca0443655f2e7603d054770b07cd8c79267145728b3261295f005053947";
    #   ports = [ "8733:8080" ];
    #   volumes = [
    #     "/var/lib/strix-halo-models:/models"
    #   ];
    #   cmd = [
    #     "llama-server"
    #     "--host" "0.0.0.0"
    #     "--port" "8080"
    #     "--model" "/models/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-UD-Q4_K_XL.gguf"
    #     "--alias" "nemotron-3.5-lightning-30b-a3b"
    #     "--temp" "1.0"
    #     "--top-p" "0.95"
    #     "--image-min-tokens" "1024"
    #     "--cont-batching"
    #     "--cache-prompt"
    #     "--cache-ram" "4096"
    #     "--kv-unified"
    #     "--checkpoint-min-step" "32768"
    #     "--threads" "16"
    #     "--threads-batch" "21"
    #     "--load-mode" "none"
    #   ];
    #   extraOptions = [
    #     "--device=/dev/kfd"
    #     "--device=/dev/dri"
    #     "--group-add=keep-groups"
    #   ];
    # };
    # 
    # containers."gemma-4" = {
    #   image = "docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-6.4.4@sha256:1c655ca0443655f2e7603d054770b07cd8c79267145728b3261295f005053947";
    #   ports = [ "8734:8080" ];
    #   volumes = [
    #     "/var/lib/strix-halo-models:/models"
    #   ];
    #   cmd = [
    #     "llama-server"
    #     "--host" "0.0.0.0"
    #     "--port" "8080"
    #     "--model" "/models/gemma-4-E4B-it-qat-UD-Q4_K_XL.gguf"
    #     "--alias" "gemma-4-e4b"
    #     "--cont-batching"
    #     "--kv-unified"
    #     "--temp" "1.0"
    #     "--top-p" "0.95"
    #     "--top-k" "64"
    #     "--min-p" "0"
    #     "--threads" "16"
    #     "--threads-batch" "21"
    #     "--load-mode" "none"
    #   ];
    #   extraOptions = [
    #     "--device=/dev/kfd"
    #     "--device=/dev/dri"
    #     "--group-add=keep-groups"
    #   ];
    # };

    # containers."memini-embed" = {
    #   image = "docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-6.4.4@sha256:1c655ca0443655f2e7603d054770b07cd8c79267145728b3261295f005053947";
    #   ports = [ "8735:8080" ];
    #   volumes = [
    #     "/var/lib/strix-halo-models:/models"
    #   ];
    #   cmd = [
    #     "llama-server"
    #     "--host" "0.0.0.0"
    #     "--port" "8080"
    #     "--model" "/models/Qwen3-Embedding-0.6B-Q8_0.gguf"
    #     "--alias" "memini-embed"
    #     "--embedding"
    #     "--cont-batching"
    #     "--kv-unified"
    #     "--threads" "6"
    #     "--threads-batch" "12"
    #     "--load-mode" "mmap"
    #   ];
    #   extraOptions = [
    #     "--device=/dev/kfd"
    #     "--device=/dev/dri"
    #     "--group-add=keep-groups"
    #   ];
    # };
    # 
    # containers."memini-rerank" = {
    #   image = "docker.io/kyuz0/amd-strix-halo-toolboxes:rocm-6.4.4@sha256:1c655ca0443655f2e7603d054770b07cd8c79267145728b3261295f005053947";
    #   ports = [ "8736:8080" ];
    #   volumes = [
    #     "/var/lib/strix-halo-models:/models"
    #   ];
    #   cmd = [
    #     "llama-server"
    #     "--host" "0.0.0.0"
    #     "--port" "8080"
    #     "--model" "/models/bge-reranker-v2-m3-Q8_0.gguf"
    #     "--alias" "memini-rerank"
    #     "--reranking"
    #     "--cont-batching"
    #     "--kv-unified"
    #     "--threads" "6"
    #     "--threads-batch" "12"
    #     "--load-mode" "mmap"
    #   ];
    #   extraOptions = [
    #     "--device=/dev/kfd"
    #     "--device=/dev/dri"
    #     "--group-add=keep-groups"
    #   ];
    # };
    
    containers."comfyui" = {
      image = "docker.io/yanwk/comfyui-boot:rocm7@sha256:c16f96a94c4760037d2d854acbe93ce594d4314b7bcb665da9f3cae225d7339c";
      autoStart = true;
      ports = [ "8188:8188" ];
      volumes = [
        "/var/lib/comfyui-data:/root/ComfyUI"
      ];
      environment = {
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
        HSA_ENABLE_SDMA = "0";
        HIP_VISIBLE_DEVICES = "0";
        ROCR_VISIBLE_DEVICES = "0";
        PYTORCH_HIP_ALLOC_CONF = "max_split_size_mb:256,garbage_collection_threshold:0.6";
        CLI_ARGS = "--listen 0.0.0.0 --port 8188 --use-pytorch-cross-attention --disable-mmap";
      };
      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        "--group-add=keep-groups"
        "--security-opt=seccomp=unconfined"
        "--ipc=host"
      ];
    };

    containers."drm-exporter" = {
      image = "ghcr.io/home-operations/drm-exporter:latest";
      ports = [ "9081:8081" ];
      volumes = [
        "/sys:/sys:ro"
      ];
      extraOptions = [
        "--device=/dev/dri"
        "--cap-add=PERFMON"
        "--cap-add=SYS_RAWIO"
        "--group-add=keep-groups"
      ];
    };

    # Second WAN vantage point, on purpose the same image the cluster runs
    # (kubernetes/apps/observability/exporters/speedtest-exporter) rather than the
    # services.prometheus.exporters.speedtest nixpkgs offers. That module builds the
    # danopstech/podocarp exporter, which emits speedtest_download_speed_Bps and
    # speedtest_latency_seconds - different names *and* different units from the
    # speedtest_download_bits_per_second / speedtest_ping_latency_milliseconds the alerts and
    # dashboard 13665 use, and no jitter metric at all. Relabelling cannot convert values, so
    # matching the image is what makes the two measurement points comparable and the existing
    # thresholds cover both without a parallel rule set.
    #
    # Digest-pinned per the repo's image-pinning rule. The exporter listens on 9798 unless
    # SPEEDTEST_PORT says otherwise (src/exporter.py), and the image declares no EXPOSE, so the
    # container side of the mapping is written out.
    #
    # Published on all interfaces and scraped by the cluster directly, for the reason given on
    # the smartctl exporter above: the Alloy push path is not a source of record.
    containers."speedtest-exporter" = {
      image = "ghcr.io/miguelndecarvalho/speedtest-exporter@sha256:f1064d49124c7fc45faabb87c6c876a2fd04e92b3dc14d4b871301217ba30fed";
      autoStart = true;
      ports = [ "9798:9798" ];
    };
  };

  # systemd.services."podman-nemotron-3.5".after = [ "download-strix-models.service" ];
  # systemd.services."podman-nemotron-3.5".wants = [ "download-strix-models.service" ];
  # systemd.services."podman-gemma-4".after = [ "download-strix-models.service" ];
  # systemd.services."podman-gemma-4".wants = [ "download-strix-models.service" ];
  # systemd.services."podman-memini-embed".after = [ "download-strix-models.service" ];
  # systemd.services."podman-memini-embed".wants = [ "download-strix-models.service" ];
  # systemd.services."podman-memini-rerank".after = [ "download-strix-models.service" ];
  # systemd.services."podman-memini-rerank".wants = [ "download-strix-models.service" ];


  # Automated model downloader
  systemd.services.download-strix-models = {
    description = "Download LLM Models for Strix Halo";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "root";
    };
    script = ''
      set -e
      mkdir -p /var/lib/strix-halo-models
      cd /var/lib/strix-halo-models

      # Download Gufo-supported Qwen3.8 Flash Next UD-Q4_K_XL
      if [ ! -s "Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf.tmp" "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/38bb39ee97821de2c9009abb7e93950eec396e66/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf"
        mv "Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf.tmp" "Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf"
      fi
      if [ ! -s "Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf.tmp" "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/38bb39ee97821de2c9009abb7e93950eec396e66/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf"
        mv "Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf.tmp" "Qwen3.8-Flash-Next-UD-Q4_K_XL-00002-of-00004.gguf"
      fi
      if [ ! -s "Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf.tmp" "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/38bb39ee97821de2c9009abb7e93950eec396e66/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf"
        mv "Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf.tmp" "Qwen3.8-Flash-Next-UD-Q4_K_XL-00003-of-00004.gguf"
      fi
      if [ ! -s "Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf.tmp" "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/38bb39ee97821de2c9009abb7e93950eec396e66/UD-Q4_K_XL/Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf"
        mv "Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf.tmp" "Qwen3.8-Flash-Next-UD-Q4_K_XL-00004-of-00004.gguf"
      fi
      if [ ! -s "mmproj-BF16.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "mmproj-BF16.gguf.tmp" "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/38bb39ee97821de2c9009abb7e93950eec396e66/mmproj-BF16.gguf"
        mv "mmproj-BF16.gguf.tmp" "mmproj-BF16.gguf"
      fi

      # Download Qwen3.8 Flash Next DFlash2 draft model for Gufo 0.40.0+ speculative decoding
      if [ ! -s "Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf.tmp" "https://huggingface.co/incoai/Qwen3.8-Flash-Next-DFlash2-GGUF/resolve/main/Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf"
        mv "Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf.tmp" "Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf"
      fi

      # Download Memini Embed
      if [ ! -s "Qwen3-Embedding-0.6B-Q8_0.gguf" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "Qwen3-Embedding-0.6B-Q8_0.gguf.tmp" "https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/resolve/main/Qwen3-Embedding-0.6B-Q8_0.gguf"
        mv "Qwen3-Embedding-0.6B-Q8_0.gguf.tmp" "Qwen3-Embedding-0.6B-Q8_0.gguf"
      fi

      # Download Memini Rerank
      if [ ! -s "bge-reranker-v2-m3-Q8_0.gguf" ]; then
        ${pkgs.curl}/bin/curl -L -o "bge-reranker-v2-m3-Q8_0.gguf.tmp" "https://huggingface.co/gpustack/bge-reranker-v2-m3-GGUF/resolve/main/bge-reranker-v2-m3-Q8_0.gguf"
        mv "bge-reranker-v2-m3-Q8_0.gguf.tmp" "bge-reranker-v2-m3-Q8_0.gguf"
      fi

      # Multiverse Models via huggingface-cli
      export HF_HUB_ENABLE_HF_TRANSFER=0
      export PATH=${pkgs.python3Packages.huggingface-hub}/bin:$PATH

      # Load HF_TOKEN if available via SOPS
      if [ -f "${config.sops.secrets.hf_token.path}" ]; then
        export HF_TOKEN=$(cat ${config.sops.secrets.hf_token.path})
      fi

      hf download Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice --local-dir Qwen3-TTS-12Hz-1.7B || true
      hf download Qwen/Qwen3-ASR-1.7B --local-dir Qwen3-ASR-1.7B || true
      hf download Qwen/Qwen-Image-2.1 --local-dir Qwen-Image-2.1 || true
      hf download Qwen/Qwen-Image-2.1-Turbo --local-dir Qwen-Image-2.1-Turbo || true
      hf download Qwen/Qwen3-Reranker-0.6B --local-dir Qwen3-Reranker-0.6B || true
      hf download m-a-p/YuE2-3B --revision 8f24312f187763b9854adeec87e437e2b03bbff1 --exclude "assets/*" --exclude "*.whl" --local-dir YuE2-3B || true
      hf download m-a-p/YuE2-Vae --revision 152733a19ad43aa67e367f9b5503ef8075bb5126 --exclude "assets/*" --local-dir YuE2-Vae || true
      hf download ggml-org/Clef-2-GGUF --include "Clef-2-Q4_K_M.gguf" --include "mmproj-Clef-2-BF16.gguf" --local-dir Clef-2 || true
      hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-Q8_K_XL/*" --include "mmproj-BF16.gguf" --local-dir qwen4-35b-a3b || true
      hf download SC117/Qwen4-35B-A3B-abliterated-UD-GGUF --include "UD-Q8_K_XL/*" --include "mmproj-BF16.gguf" --local-dir qwen4-35b-a3b-uncensored || true
      hf download unsloth/Muse-Glimmer-1.5-30B-GGUF --include "Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf" --include "dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf" --include "mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf" --local-dir muse-glimmer-1.5 || true
      hf download unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF --revision 230bd63684ec5070de38c6feecec8ce2767de429 --include "UD-Q4_K_XL/*" --include "mmproj-BF16.gguf" --include "mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf" --local-dir nemochonk-nano || true
      hf download huihui-ai/Huihui-Qwen3.8-Flash-Next-abliterated-v2-GGUF --include "unsloth-UD-Q4_K_XL-V2/*.gguf" --local-dir qwen38-flash-next-uncensored || true
    '';
  };

  # Automated ComfyUI model downloader
  systemd.services.download-comfyui-models = {
    description = "Download Diffusion Models for ComfyUI";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "root";
    };
    script = ''
      set -e
      mkdir -p /var/lib/comfyui-data/models/checkpoints
      cd /var/lib/comfyui-data/models/checkpoints

      # Download SDXL Base 1.0 (standard for Open-WebUI)
      if [ ! -s "sd_xl_base_1.0.safetensors" ]; then
        ${pkgs.curl}/bin/curl --retry 5 -C - -L -o "sd_xl_base_1.0.safetensors.tmp" "https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0/resolve/main/sd_xl_base_1.0.safetensors"
        mv "sd_xl_base_1.0.safetensors.tmp" "sd_xl_base_1.0.safetensors"
      fi
    '';
  };

  # Podman requires bind mount source directories to exist beforehand
  systemd.tmpfiles.rules = [
    "d /var/lib/halogen-models 0755 root root -"
    "d /var/lib/strix-halo-models 0755 root root -"
    "d /var/lib/strix-halo-models/cache 0777 root root -"
    "d /var/lib/strix-halo-models/cache-q4 0777 root root -"
    "d /var/lib/strix-halo-models/cache-q4-uncensored 0777 root root -"
    "d /var/lib/strix-halo-models/cache-nemochonk 0777 root root -"
    "d /var/lib/strix-halo-models/cache-uncensored 0777 root root -"
    "d /var/lib/whisper-cache 0755 root root -"
    "d /var/lib/comfyui-data 0755 root root -"
  ];

  # On-demand GTT model swapper on :8732 (stock vs Huihui abliterated-v2 Qwen3.8-Flash-Next).
  # Each UD-Q4_K_XL model needs ~96 GiB GTT out of 112 GiB total, so llama-swap enforces
  # mutual exclusion and swaps containers automatically (~10-15s from NVMe) on request.
  environment.etc."llama-swap/config.yaml".text = ''
    healthCheckTimeout: 240
    startPort: 18080

    models:
      "qwen3.8-flash-next":
        cmd: >-
          podman run --rm --name llama-swap-qwen38-flash-next
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve llm
          --host 0.0.0.0 --port 8080
          --model /models/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf
          --mmproj /models/mmproj-BF16.gguf
          --served-model-name qwen3.8-flash-next
          --speculative dflash2
          --dflash-model /models/Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf
          --cache-ram-bytes 4294967296
          --cache-disk /models/cache
          --cache-disk-bytes 17179869184
          --context 200000
          --sessions 2
          --max-pending 16
          --stall-timeout-ms 90000
        cmdStop: "podman rm -f -t 15 llama-swap-qwen38-flash-next"
        checkEndpoint: /health
        ttl: 900

      "qwen3.8-flash-next-uncensored":
        cmd: >-
          podman run --rm --name llama-swap-qwen38-flash-next-uncensored
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve llm
          --host 0.0.0.0 --port 8080
          --model /models/qwen38-flash-next-uncensored/unsloth-UD-Q4_K_XL-V2/Qwen3.8-Flash-Next-UD-Q4_K_XL-00001-of-00004.gguf
          --mmproj /models/mmproj-BF16.gguf
          --served-model-name qwen3.8-flash-next-uncensored
          --speculative dflash2
          --dflash-model /models/Qwen3.8-Flash-Next-DFlash2-Q4_K_M.gguf
          --cache-ram-bytes 4294967296
          --cache-disk /models/cache-uncensored
          --cache-disk-bytes 17179869184
          --context 200000
          --sessions 2
          --max-pending 16
          --stall-timeout-ms 90000
        cmdStop: "podman rm -f -t 15 llama-swap-qwen38-flash-next-uncensored"
        checkEndpoint: /health
        ttl: 900

      "qwen4-35b-a3b":
        cmd: >-
          podman run --rm --name llama-swap-qwen4-35b-a3b
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve llm
          --host 0.0.0.0 --port 8080
          --model /models/qwen4-35b-a3b/UD-Q8_K_XL/Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf
          --mmproj /models/qwen4-35b-a3b/mmproj-BF16.gguf
          --served-model-name qwen4-35b-a3b
          --speculative mtp
          --cache-ram-bytes 8589934592
          --cache-disk /models/cache-q4
          --cache-disk-bytes 17179869184
          --context 200000
          --sessions 3
          --max-pending 16
          --stall-timeout-ms 90000
        cmdStop: "podman rm -f -t 15 llama-swap-qwen4-35b-a3b"
        checkEndpoint: /health
        ttl: 900

      "qwen4-35b-a3b-uncensored":
        cmd: >-
          podman run --rm --name llama-swap-qwen4-35b-a3b-uncensored
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve llm
          --host 0.0.0.0 --port 8080
          --model /models/qwen4-35b-a3b-uncensored/UD-Q8_K_XL/Qwen4-35B-A3B-abliterated-UD-Q8_K_XL-00001-of-00002.gguf
          --mmproj /models/qwen4-35b-a3b-uncensored/mmproj-BF16.gguf
          --served-model-name qwen4-35b-a3b-uncensored
          --speculative mtp
          --cache-ram-bytes 8589934592
          --cache-disk /models/cache-q4-uncensored
          --cache-disk-bytes 17179869184
          --context 200000
          --sessions 3
          --max-pending 16
          --stall-timeout-ms 90000
        cmdStop: "podman rm -f -t 15 llama-swap-qwen4-35b-a3b-uncensored"
        checkEndpoint: /health
        ttl: 900

      "nemochonk-nano":
        cmd: >-
          podman run --rm --name llama-swap-nemochonk-nano
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve llm
          --host 0.0.0.0 --port 8080
          --model /models/nemochonk-nano/UD-Q4_K_XL/NemoChonk-Nano-95B-A7B-Preview-UD-Q4_K_XL-00001-of-00002.gguf
          --mmproj /models/nemochonk-nano/mmproj-BF16.gguf
          --served-model-name nemochonk-nano
          --context 524288
          --max-tokens 65536
          --sessions 4
          --max-request-bytes 67108864
          --speculative mtp
          --mtp-model /models/nemochonk-nano/mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf
          --temperature 1.0
          --top-p 1.0
          --top-k 0
          --min-p 0.005
          --reasoning-effort high
          --cache-ram-bytes 17179869184
          --cache-disk /models/cache-nemochonk
          --cache-disk-bytes 17179869184
          --max-pending 16
          --stall-timeout-ms 90000
        cmdStop: "podman rm -f -t 15 llama-swap-nemochonk-nano"
        checkEndpoint: /health

      "muse-glimmer-1.5":
        cmd: >-
          podman run --rm --name llama-swap-muse-glimmer-1-5
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/ggml-org/llama.cpp:server-rocm@sha256:34c9379f029047be76ce61ec95fc56656b46cf297564587904715d05dc5ad2b0
          --host 0.0.0.0 --port 8080
          --model /models/muse-glimmer-1.5/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf
          --mmproj /models/muse-glimmer-1.5/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf
          -md /models/muse-glimmer-1.5/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf
          --spec-type draft-dflash2
          --spec-draft-n-max 15
          --alias muse-glimmer-1.5
          --jinja
          --flash-attn on
          --cont-batching
          --kv-unified
          --cache-type-k q8_0
          --cache-type-v q8_0
          --n-gpu-layers 999
          -c 131072
          --parallel 1
        cmdStop: "podman rm -f -t 15 llama-swap-muse-glimmer-1-5"
        checkEndpoint: /health
        ttl: 900

      "qwen-image-2.1":
        cmd: >-
          podman run --rm --name llama-swap-qwen-image
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve image
          --host 0.0.0.0 --port 8080
          --model /models/Qwen-Image-2.1
          --served-model-name qwen-image-2.1
        cmdStop: "podman rm -f -t 15 llama-swap-qwen-image"
        checkEndpoint: /health
        ttl: 300

      "qwen-image-2.1-turbo":
        cmd: >-
          podman run --rm --name llama-swap-qwen-image-turbo
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve image
          --host 0.0.0.0 --port 8080
          --model /models/Qwen-Image-2.1-Turbo
          --served-model-name qwen-image-2.1-turbo
        cmdStop: "podman rm -f -t 15 llama-swap-qwen-image-turbo"
        checkEndpoint: /health
        ttl: 300

      "qwen3-tts":
        cmd: >-
          podman run --rm --name llama-swap-qwen3-tts
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve tts
          --host 0.0.0.0 --port 8080
          --model /models/Qwen3-TTS-12Hz-1.7B
          --served-model-name qwen3-tts
        cmdStop: "podman rm -f -t 15 llama-swap-qwen3-tts"
        checkEndpoint: /health
        ttl: 300

      "qwen3-asr":
        cmd: >-
          podman run --rm --name llama-swap-qwen3-asr
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve asr
          --host 0.0.0.0 --port 8080
          --model /models/Qwen3-ASR-1.7B
          --served-model-name qwen3-asr
        cmdStop: "podman rm -f -t 15 llama-swap-qwen3-asr"
        checkEndpoint: /health
        ttl: 300

      "yue2-3b":
        cmd: >-
          podman run --rm --name llama-swap-yue2-3b
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve audio-generation
          --host 0.0.0.0 --port 8080
          --model /models/YuE2-3B
          --vae-model /models/YuE2-Vae
          --served-model-name yue2-3b
        cmdStop: "podman rm -f -t 15 llama-swap-yue2-3b"
        checkEndpoint: /health
        ttl: 300

      "clef-2":
        cmd: >-
          podman run --rm --name llama-swap-clef-2
          -p 127.0.0.1:''${PORT}:8080
          -v /var/lib/strix-halo-models:/models
          -e HSA_OVERRIDE_GFX_VERSION=11.5.1
          --device=/dev/kfd --device=/dev/dri
          --group-add=keep-groups --ipc=host --ulimit=memlock=-1:-1
          ghcr.io/gufo-org/toolboxes/gufo-runtime:0.46.0@sha256:2f943a0adcc5ecc08e64abf3f28ad9ef24f228be6636cf2e62ddc20f4d4ff75c
          gufo serve decision
          --host 0.0.0.0 --port 8080
          --model /models/Clef-2/Clef-2-Q4_K_M.gguf
          --mmproj /models/Clef-2/mmproj-Clef-2-BF16.gguf
          --served-model-name clef-2
        cmdStop: "podman rm -f -t 15 llama-swap-clef-2"
        checkEndpoint: /health
        ttl: 300

    groups:
      llm:
        swap: true
        exclusive: true
        members:
          - nemochonk-nano
          - qwen4-35b-a3b
          - qwen4-35b-a3b-uncensored
          - qwen3.8-flash-next
          - qwen3.8-flash-next-uncensored
          - muse-glimmer-1.5
      image:
        swap: true
        exclusive: true
        members:
          - qwen-image-2.1
          - qwen-image-2.1-turbo
      audio:
        swap: true
        exclusive: false
        members:
          - qwen3-tts
          - qwen3-asr
          - yue2-3b
      decision:
        swap: true
        exclusive: false
        members:
          - clef-2
  '';

  systemd.services.llama-swap = {
    description = "llama-swap on-demand LLM model swapper on :8732";
    after = [ "network-online.target" "podman.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ config.environment.etc."llama-swap/config.yaml".source ];
    path = [ pkgs.podman pkgs.coreutils ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = "-${pkgs.podman}/bin/podman rm -f llama-swap-qwen38-flash-next llama-swap-qwen38-flash-next-uncensored llama-swap-qwen4-35b-a3b llama-swap-qwen4-35b-a3b-uncensored llama-swap-nemochonk-nano llama-swap-muse-glimmer-1-5 llama-swap-qwen-image llama-swap-qwen-image-turbo llama-swap-qwen3-tts llama-swap-qwen3-asr llama-swap-yue2-3b llama-swap-clef-2";
      ExecStart = "${pkgs.llama-swap}/bin/llama-swap --config /etc/llama-swap/config.yaml --listen 0.0.0.0:8732";
      ExecStopPost = "-${pkgs.podman}/bin/podman rm -f -t 15 llama-swap-qwen38-flash-next llama-swap-qwen38-flash-next-uncensored llama-swap-qwen4-35b-a3b llama-swap-qwen4-35b-a3b-uncensored llama-swap-nemochonk-nano llama-swap-muse-glimmer-1-5 llama-swap-qwen-image llama-swap-qwen-image-turbo llama-swap-qwen3-tts llama-swap-qwen3-asr llama-swap-yue2-3b llama-swap-clef-2";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # --- TELEMETRY AGENT (single agent: logs, metrics, profiles, traces) ---
  # Pushes all four signals to the in-cluster alloy-receiver gateway via envoy-internal:
  #   logs      -> https://logs-ingest.cloudjur.com/loki/api/v1/push
  #   metrics   -> https://metrics-ingest.cloudjur.com/api/v1/write
  #   profiles  -> https://profiles-ingest.cloudjur.com/ingest
  #   traces    -> https://traces-ingest.cloudjur.com  (OTLP/HTTP, via beyla.ebpf)
  #
  # NOTE: pyroscope.ebpf and beyla.ebpf require root + BTF (present on this
  # kernel), so the upstream DynamicUser default is overridden below.
  environment.etc."alloy/config.alloy".text = ''
    // ------------------------------------------------------------------
    // LOGS: journald (halogen container + host) -> Loki
    // ------------------------------------------------------------------
    loki.relabel "journal" {
      forward_to = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label  = "unit"
      }
      rule {
        source_labels = ["__journal_priority_keyword"]
        target_label  = "level"
      }
    }

    loki.source.journal "host" {
      forward_to    = [loki.write.ingest.receiver]
      relabel_rules = loki.relabel.journal.rules
      labels        = { node = "strix-halo", source = "journald" }
    }

    loki.write "ingest" {
      endpoint {
        url = "https://logs-ingest.cloudjur.com/loki/api/v1/push"
        max_backoff_period = "5m"
      }
    }

    // ------------------------------------------------------------------
    // METRICS: scrape local node-exporter + halogen -> Prometheus remote-write
    // Labels replicate the previous pull-based ScrapeConfigs exactly so the
    // dashboards keep working after the pull targets were removed.
    // ------------------------------------------------------------------
    prometheus.scrape "node_exporter" {
      targets = [
        { __address__ = "127.0.0.1:9100", instance = "192.168.1.149:9100" },
      ]
      forward_to = [prometheus.relabel.node_exporter.receiver]
    }

    prometheus.relabel "node_exporter" {
      rule {
        target_label = "job"
        replacement  = "node-exporter"
      }
      forward_to = [prometheus.remote_write.ingest.receiver]
    }

    prometheus.scrape "gufo" {
      targets = [
        { __address__ = "127.0.0.1:8732", instance = "192.168.1.149:8732" },
      ]
      forward_to = [prometheus.relabel.gufo.receiver]
    }

    prometheus.relabel "gufo" {
      rule {
        target_label = "job"
        replacement  = "gufo"
      }
      rule {
        target_label = "namespace"
        replacement  = "llm"
      }
      rule {
        target_label = "node"
        replacement  = "strix-halo"
      }
      rule {
        target_label = "service"
        replacement  = "gufo"
      }
      forward_to = [prometheus.remote_write.ingest.receiver]
    }

    prometheus.remote_write "ingest" {
      endpoint {
        url = "https://metrics-ingest.cloudjur.com/api/v1/metrics/write"
      }
    }

    // ------------------------------------------------------------------
    // PROFILES: eBPF CPU profiling of the gufo process -> Pyroscope
    // ------------------------------------------------------------------
    pyroscope.ebpf "gufo" {
      targets = [
        { __address__ = "gufo" },
      ]
      forward_to = [pyroscope.write.ingest.receiver]
    }

    pyroscope.write "ingest" {
      endpoint {
        url = "https://profiles-ingest.cloudjur.com/ingest"
      }
    }

    // ------------------------------------------------------------------
    // TRACES: eBPF auto-instrumentation of gufo HTTP -> OTLP
    // Runs inside Alloy as a child process (same root/eBPF perms as profiling).
    // Discovery by open_ports works across the container netns because Alloy
    // runs on the host as root and sees every socket via eBPF.
    // ------------------------------------------------------------------
    beyla.ebpf "gufo" {
      discovery {
        instrument {
          open_ports = "8732,8738,8739,8740,8741,8742,8743,8744,8745,8746"
          name       = "gufo"
        }
      }
      traces {
        instrumentations = ["http"]
      }
      output {
        traces = [otelcol.processor.batch.traces.input]
      }
    }

    otelcol.processor.batch "traces" {
      output {
        traces = [otelcol.exporter.otlphttp.traces.input]
      }
    }

    otelcol.exporter.otlphttp "traces" {
      client {
        endpoint = "https://traces-ingest.cloudjur.com"
      }
    }
  '';

  services.alloy = {
    enable = true;
    extraFlags = [ "--server.http.listen-addr=127.0.0.1:12345" ];
  };

  # pyroscope.ebpf needs root (eBPF + perf events); drop the DynamicUser default.
  systemd.services.alloy = {
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = lib.mkForce "root";
      SupplementaryGroups = [ "systemd-journal" ];
    };
    # wait for network so the ingest endpoints resolve at startup
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
  };

  # NOTE: Tracing is handled by the beyla.ebpf component inside Alloy (see the
  # config.alloy block above). The previous standalone Beyla container was
  # removed because ghcr.io/grafana/beyla:latest is no longer publicly
  # pullable — Beyla's images migrated to Google Artifact Registry and the
  # project was donated to OpenTelemetry (now OBI). Running beyla.ebpf inside
  # Alloy keeps a single telemetry agent on this host.
}
