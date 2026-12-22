# Install as ~/.config/fish/functions/sandbox.fish (or manage it with chezmoi).
# PI_SANDBOX_ROOT may override the default sandbox repository location.

function __pi_sandbox_select_workspace --description 'Select a registered Pi sandbox workspace'
    set -l backend $argv[1]
    set -l workspaces ($backend workspace list --plain); or return $status

    if test (count $workspaces) -eq 0
        echo 'No workspaces registered. Run: sandbox workspace add PATH' >&2
        return 1
    end

    if command -q fzf
        printf '%s\n' $workspaces | command fzf --prompt='Pi workspace> ' --height=40% --reverse
        return $pipestatus[2]
    end

    echo 'Select workspace:' >&2
    for index in (seq (count $workspaces))
        printf '  %d) %s\n' $index $workspaces[$index] >&2
    end

    read --prompt-str='Workspace number: ' selection
    if not string match --quiet --regex '^[0-9]+$' -- $selection
        echo 'Invalid workspace selection.' >&2
        return 2
    end
    if test $selection -lt 1 -o $selection -gt (count $workspaces)
        echo 'Invalid workspace selection.' >&2
        return 2
    end

    printf '%s\n' $workspaces[$selection]
end

function sandbox --description 'Manage the Pi sandbox runtime and workspaces'
    set -l sandbox_root "$HOME/Projects/pi-sandbox-build"
    if set -q PI_SANDBOX_ROOT; and test -n "$PI_SANDBOX_ROOT"
        set sandbox_root "$PI_SANDBOX_ROOT"
    end

    set -l backend "$sandbox_root/scripts/sandbox.sh"
    if not test -x "$backend"
        echo "Pi sandbox backend not found or not executable: $backend" >&2
        echo 'Set PI_SANDBOX_ROOT to the sandbox repository path.' >&2
        return 1
    end

    set -l action ''
    set -l subcommand ''
    test (count $argv) -ge 1; and set action $argv[1]
    test (count $argv) -ge 2; and set subcommand $argv[2]

    if contains -- $action workspace ws; and test "$subcommand" = use; and test (count $argv) -eq 2
        set -l selected (__pi_sandbox_select_workspace "$backend"); or return $status
        command "$backend" workspace use "$selected"
        return $status
    end

    if test "$action" = work
        if test (count $argv) -eq 1; or begin
            test "$subcommand" = online; and test (count $argv) -eq 2
        end
            set -l selected (__pi_sandbox_select_workspace "$backend"); or return $status
            set -a argv "$selected"
        end
    end

    command "$backend" $argv
end

function __pi_sandbox_work_arguments
    set -l words (commandline -opc)
    test (count $words) -ge 2; and test "$words[2]" = work; or return 1
    test (count $words) -eq 2; and return 0
    test "$argv[1]" = path; and test (count $words) -eq 3; and test "$words[3]" = online
end

complete -c sandbox -f
complete -c sandbox -n '__fish_use_subcommand' \
    -a 'workspace ws work start stop up down restart recreate build rebuild rebuild-no-cache update shell logs proxy-logs proxy-reload status ps validate cleanup help'
complete -c sandbox -n '__pi_sandbox_work_arguments mode' -a online -d 'Open Work with public IPv4'
complete -c sandbox -n '__pi_sandbox_work_arguments path' -a '(__fish_complete_directories (commandline -ct))'
complete -c sandbox -n '__fish_seen_subcommand_from workspace ws; and not __fish_seen_subcommand_from add remove rm list ls current use help' \
    -a 'add remove list current use help'
complete -c sandbox -n '__fish_seen_subcommand_from build rebuild rebuild-no-cache' \
    -a 'base proxy pi all'
complete -c sandbox -n '__fish_seen_subcommand_from update; and not __fish_seen_subcommand_from pi' \
    -a pi -d 'Update the Pi agent image'
complete -c sandbox -n '__fish_seen_subcommand_from add remove rm use' -F
