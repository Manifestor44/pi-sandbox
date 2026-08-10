# Path: ~/.config/fish/functions/sandbox.fish
# Chezmoi: managed
# Purpose: Manage Pi sandbox stack with fast target builds, TZ args, and default Pi v0.83.0

function sandbox --description 'Manage the Pi sandbox stack'
    set -l project_dir /home/dev/data/projects/pi-sandbox-build
    set -l old_pwd $PWD
    set -l result 0
    set -l action $argv[1]

    if not test -d "$project_dir"
        echo "Sandbox repository not found: $project_dir" >&2
        return 1
    end

    for file in \
            compose/base.yml \
            compose/agent.pi.yml \
            compose/user.agent.pi.override.yml \
            compose/user.override.yml
        if not test -f "$project_dir/$file"
            echo "Compose file not found: $project_dir/$file" >&2
            return 1
        end
    end

    cd "$project_dir"; or return 1

    set -l compose_files \
        -f compose/base.yml \
        -f compose/agent.pi.yml \
        -f compose/user.agent.pi.override.yml \
        -f compose/user.override.yml

    switch "$action"
        case start
            command podman-compose $compose_files start
            set result $status

        case stop
            command podman-compose $compose_files stop
            set result $status

        case up
            command podman-compose $compose_files up -d
            set result $status

        case down
            command podman-compose $compose_files down
            set result $status

        case restart
            command podman-compose $compose_files restart
            set result $status

        case recreate
            command podman-compose $compose_files up -d --force-recreate
            set result $status

        case build rebuild rebuild-no-cache
            set -l target $argv[2]
            test -n "$target"; or set target all

            set -l tag local
            set -q TAG; and set tag $TAG

            # Default to version 0.84.1 unless environment variable PI_VERSION is set
            set -l pi_version 0.84.1
            set -q PI_VERSION; and set pi_version $PI_VERSION

            # Pass timezone build argument (defaults to Europe/Berlin or $TZ)
            set -l tz Europe/Berlin
            set -q TZ; and set tz $TZ

            set -l stacks
            set -q STACKS; and set stacks $STACKS

            set -l base_image "agent-sandbox-base:$tag"
            set -l proxy_image "pi-proxy:$tag"
            set -l agent_image "pi-agent:$tag"

            set -l build_options
            if test "$action" = rebuild-no-cache
                set -a build_options --no-cache
            end
            if test (count $argv) -gt 2
                set -a build_options $argv[3..-1]
            end

            # Shared build args including TZ
            set -l common_build_args --build-arg "TZ=$tz"

            switch "$target"
                case base
                    command podman build $build_options $common_build_args \
                        --build-arg "STACKS=$stacks" \
                        -t "$base_image" images/base
                    set result $status

                case proxy
                    command podman build $build_options $common_build_args \
                        -t "$proxy_image" images/proxy
                    set result $status

                case pi agent
                    # Only build base image if it does NOT exist yet
                    if not command podman image exists "$base_image"
                        echo "Base image '$base_image' not found. Building base image first..."
                        command podman build $common_build_args \
                            --build-arg "STACKS=$stacks" \
                            -t "$base_image" images/base
                        set result $status
                    end

                    if test $result -eq 0
                        echo "Building Pi agent image '$agent_image' (version: $pi_version, TZ: $tz)..."
                        command podman build $build_options $common_build_args \
                            --build-arg "BASE_IMAGE=$base_image" \
                            --build-arg "PI_VERSION=$pi_version" \
                            -t "$agent_image" images/agents/pi
                        set result $status
                    end

                case all
                    command podman build $build_options $common_build_args \
                        --build-arg "STACKS=$stacks" \
                        -t "$base_image" images/base
                    set result $status

                    if test $result -eq 0
                        command podman build $build_options $common_build_args \
                            -t "$proxy_image" images/proxy
                        set result $status
                    end

                    if test $result -eq 0
                        command podman build $build_options $common_build_args \
                            --build-arg "BASE_IMAGE=$base_image" \
                            --build-arg "PI_VERSION=$pi_version" \
                            -t "$agent_image" images/agents/pi
                        set result $status
                    end

                case '*'
                    echo 'Usage: sandbox build|rebuild|rebuild-no-cache [base|proxy|pi|all] [podman build options...]' >&2
                    set result 2
            end

            if test $result -eq 0 -a "$action" != build
                command podman-compose $compose_files down
                and command podman-compose $compose_files up -d
                set result $status
            end

        case shell
            if test (count $argv) -gt 1
                command podman-compose $compose_files exec \
                    --user dev \
                    --workdir /workspace \
                    agent $argv[2..-1]
            else
                command podman-compose $compose_files exec \
                    --user dev \
                    --workdir /workspace \
                    agent zsh
            end
            set result $status

        case logs
            if test (count $argv) -gt 1
                command podman-compose $compose_files logs -f $argv[2]
            else
                command podman-compose $compose_files logs -f
            end
            set result $status

        case proxy-logs
            command podman-compose $compose_files logs -f proxy
            set result $status

        case proxy-reload
            set -l proxy_id (command podman ps -q --filter name=proxy)
            if test -z "$proxy_id"
                echo 'Proxy container is not running. Run: sandbox up' >&2
                set result 1
            else
                command podman kill --signal HUP "$proxy_id" >/dev/null
                set result $status
                test $result -eq 0; and echo 'Proxy reload signal sent.'
            end

        case status ps
            command podman-compose $compose_files ps
            set result $status

        case validate
            set -l proxy_id (command podman-compose $compose_files ps -q proxy)
            set -l agent_id (command podman-compose $compose_files ps -q agent)

            if test -z "$proxy_id" -o -z "$agent_id"
                echo 'Proxy and agent must be running. Run: sandbox up' >&2
                set result 1
            else
                echo '=== Checking proxy health ==='
                command podman exec "$proxy_id" nc -z localhost 8080
                and echo '  proxy: OK'
                or begin
                    echo '  proxy: FAIL'
                    set result 1
                end

                echo '=== Checking Pi agent ==='
                command podman exec "$agent_id" sh -c 'command -v pi >/dev/null'
                and echo '  pi: OK'
                or begin
                    echo '  pi: FAIL'
                    set result 1
                end

                echo '=== Checking firewall ==='
                command podman exec "$agent_id" sh -c 'iptables -S OUTPUT | grep -q "^-P OUTPUT DROP"'
                and echo '  firewall: OK'
                or begin
                    echo '  firewall: FAIL'
                    set result 1
                end

                echo '=== Checking proxy CA ==='
                command podman exec "$agent_id" test -f /etc/ssl/certs/mitmproxy-ca.pem
                and echo '  CA: OK'
                or begin
                    echo '  CA: FAIL'
                    set result 1
                end
            end

        case '' help --help -h
            echo 'Usage: sandbox COMMAND [ARGUMENTS]'
            echo
            echo 'Lifecycle:'
            echo '  start                          Start existing stopped containers'
            echo '  stop                           Stop containers without removing them'
            echo '  up                             Create/start stack and apply Compose changes'
            echo '  down                           Stop and remove stack containers/network'
            echo '  restart                        Restart existing containers'
            echo '  recreate                       Force-recreate from current Compose files'
            echo
            echo 'Images:'
            echo '  build [base|proxy|pi|all]      Build images only'
            echo '  rebuild [TARGET]               Build, then down and up'
            echo '  rebuild-no-cache [TARGET]      Same without build cache'
            echo
            echo 'Operation:'
            echo '  shell [COMMAND...]             Open agent shell or run a command'
            echo '  logs [SERVICE]                 Follow logs'
            echo '  proxy-logs                     Follow proxy logs'
            echo '  proxy-reload                   Reload proxy policy with SIGHUP'
            echo '  status                         Show stack status'
            echo '  validate                       Run smoke tests'

        case '*'
            echo "Unknown sandbox command: $action" >&2
            echo 'Run: sandbox help' >&2
            set result 2
    end

    cd "$old_pwd"
    return $result
end
