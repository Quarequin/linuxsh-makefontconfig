#!/bin/sh
set -e

VERBOSE=0
FORCE=0
OVERWRITE=0
MODE="alias"
SOURCE_YML=""
DIST_CONF=""

show_usage() {
    printf "Usage: %s [options] <source.yml> <dist.conf>\n\n" "$0"
    printf "Options:\n"
    printf "  -m, --mode <MODE>    Generator mode: alias (default) or match\n"
    printf "  -v, --verbose        Show progress log without timestamps\n"
    printf "  -f, --force          Skip interactive confirmation prompt\n"
    printf "  -w, -o, --overwrite  Allow overwriting existing output file\n"
    printf "  -h, --help           Show usage instructions\n"
}

# Parse options and option stacking (e.g. -vfw)
while [ $# -gt 0 ]; do
    case "$1" in
        --verbose) VERBOSE=1; shift ;;
        --force) FORCE=1; shift ;;
        --overwrite) OVERWRITE=1; shift ;;
        --mode)
            [ $# -lt 2 ] && { printf "Error: --mode requires an argument.\n" >&2; exit 1; }
            MODE="$2"; shift 2 ;;
        --mode=*)
            MODE="${1#--mode=}"; shift ;;
        --help) show_usage; exit 0 ;;
        --*)
            printf "Error: Unknown option '%s'\n" "$1" >&2
            exit 1
            ;;
        -[!-]*)
            opts="${1#-}"
            shift
            while [ -n "$opts" ]; do
                opt=$(printf "%.1s" "$opts")
                opts="${opts#?}"
                case "$opt" in
                    v) VERBOSE=1 ;;
                    f) FORCE=1 ;;
                    w|o) OVERWRITE=1 ;;
                    h) show_usage; exit 0 ;;
                    m)
                        if [ -n "$opts" ]; then
                            MODE="$opts"
                            opts=""
                        elif [ $# -gt 0 ]; then
                            MODE="$1"
                            shift
                        else
                            printf "Error: -m requires an argument.\n" >&2
                            exit 1
                        fi
                        ;;
                    *)
                        printf "Error: Unknown flag '-%s'\n" "$opt" >&2
                        exit 1
                        ;;
                esac
            done
            ;;
        *)
            if [ -z "$SOURCE_YML" ]; then
                SOURCE_YML="$1"
            elif [ -z "$DIST_CONF" ]; then
                DIST_CONF="$1"
            else
                printf "Error: Unexpected argument '%s'\n" "$1" >&2
                exit 1
            fi
            shift
            ;;
    esac
done

case "$MODE" in
    alias|match) ;;
    *)
        printf "Error: Invalid mode '%s' (expected 'alias' or 'match').\n" "$MODE" >&2
        exit 1
        ;;
esac

if [ -z "$SOURCE_YML" ] || [ -z "$DIST_CONF" ]; then
    printf "Error: Missing required arguments.\n\n" >&2
    show_usage
    exit 1
fi

if [ ! -f "$SOURCE_YML" ]; then
    printf "Error: Source YAML file '%s' does not exist.\n" "$SOURCE_YML" >&2
    exit 1
fi

if [ -f "$DIST_CONF" ] && [ "$OVERWRITE" -eq 0 ]; then
    printf "Error: Destination file '%s' already exists. Use -w or --overwrite to overwrite.\n" "$DIST_CONF" >&2
    exit 1
fi

printf "+================================================+\n"
printf "|        Fontconfig Configuration Generator      |\n"
printf "+================================================+\n"
printf " Mode             : %s\n" "$MODE"
printf " Source YAML      : %s\n" "$SOURCE_YML"
printf " Destination XML  : %s\n" "$DIST_CONF"
printf " Overwrite Mode   : %s\n" "$([ "$OVERWRITE" -eq 1 ] && echo "YES" || echo "NO")"
printf " Verbose Output   : %s\n" "$([ "$VERBOSE" -eq 1 ] && echo "YES" || echo "NO")"
printf "+================================================+\n"

if [ "$FORCE" -eq 0 ]; then
    printf "Do you want to start processing? [y/N]: "
    read answer
    case "$answer" in
        [yY]|[yY][eE][sS]) printf "Starting process...\n" ;;
        *) printf "Operation cancelled by user.\n"; exit 0 ;;
    esac
fi

TEMP_FILE="$(mktemp 2>/dev/null || echo "/tmp/fc_gen_$$")"
trap 'rm -f "$TEMP_FILE"' EXIT INT TERM

if [ "$MODE" = "alias" ]; then
    awk -v verbose="$VERBOSE" '
    BEGIN {
        section = ""
        curr_group = ""
        num_key_groups = 0
    }
    function log_status(pct, status) {
        if (verbose == 1) printf "[LOG %3d%%] %s\n", pct, status > "/dev/stderr"
        else printf "\rProgress: %3d%% | Status: %-50s", pct, status > "/dev/stderr"
    }
    function trim_item(s) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        gsub(/^["\047]|["\047]$/, "", s)
        return s
    }
    function xml_esc(s) {
        gsub(/&/, "\\&amp;", s)
        gsub(/</, "\\&lt;", s)
        gsub(/>/, "\\&gt;", s)
        return s
    }
    function print_val_items(grp, depth,   v, item, ref_grp) {
        if (depth > 32) return
        for (v = 1; v <= val_count[grp]; v++) {
            item = val_items[grp, v]
            if (item ~ /^REF:/) {
                ref_grp = substr(item, 5)
                print_val_items(ref_grp, depth + 1)
            } else {
                print "      <family>" xml_esc(item) "</family>"
            }
        }
    }
    {
        gsub(/\r/, "")
        line = $0

        if (line ~ /^[[:space:]]*#/ || line ~ /^[[:space:]]*$/) next

        if (line ~ /^[[:space:]]*alias:[[:space:]]*$/ || line ~ /^[[:space:]]*---key---/) {
            section = "key"
            curr_group = ""
            next
        }
        if (line ~ /^[[:space:]]*pef:[[:space:]]*$/ || line ~ /^[[:space:]]*---val---/) {
            section = "val"
            curr_group = ""
            next
        }

        if (line ~ /^[[:space:]]*(-[[:space:]]*)?[A-Za-z0-9_-]+:[[:space:]]*$/) {
            sub(/^[[:space:]]*-[[:space:]]*/, "", line)
            sub(/:[[:space:]]*$/, "", line)
            curr_group = trim_item(line)
            if (curr_group != "" && section == "key" && !(curr_group in key_group_seen)) {
                key_group_seen[curr_group] = 1
                num_key_groups++
                key_group_list[num_key_groups] = curr_group
            }
            next
        }

        if (section == "val" && line ~ /^[[:space:]]*(-[[:space:]]*)?(>|---|\[\[)/) {
            sub(/^[[:space:]]*(-[[:space:]]*)?(>|---|\[\[)[[:space:]]*/, "", line)
            sub(/\]\][[:space:]]*$/, "", line)
            ref_name = trim_item(line)
            if (curr_group != "" && ref_name != "") {
                val_count[curr_group]++
                val_items[curr_group, val_count[curr_group]] = "REF:" ref_name
            }
            next
        }

        if (line ~ /^[[:space:]]*-[[:space:]]+/) {
            sub(/^[[:space:]]*-[[:space:]]+/, "", line)
            item = trim_item(line)
            if (curr_group != "" && item != "") {
                if (section == "val") {
                    val_count[curr_group]++
                    val_items[curr_group, val_count[curr_group]] = item
                } else if (section == "key") {
                    key_count[curr_group]++
                    key_items[curr_group, key_count[curr_group]] = item
                }
            }
        }
    }
    END {
        total_targets = 0
        for (g = 1; g <= num_key_groups; g++) total_targets += key_count[key_group_list[g]]
        if (total_targets == 0) total_targets = 1
        log_status(0, "Initializing alias parser...")
        print "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        print "<!DOCTYPE fontconfig SYSTEM \"fonts.dtd\">"
        print "<fontconfig>"
        print "  <!-- Generic name aliasing -->"
        processed = 0
        for (g = 1; g <= num_key_groups; g++) {
            grp = key_group_list[g]
            for (k = 1; k <= key_count[grp]; k++) {
                target_font = key_items[grp, k]
                processed++
                pct = int((processed / total_targets) * 100)
                if (pct > 100) pct = 100
                log_status(pct, "Processing alias: " target_font)
                print "  <alias>"
                print "    <family>" xml_esc(target_font) "</family>"
                print "    <prefer>"
                print_val_items(grp, 0)
                print "    </prefer>"
                print "  </alias>"
            }
        }
        print "</fontconfig>"
        log_status(100, "Processing complete!")
        if (verbose != 1) printf "\n" > "/dev/stderr"
    }
    ' "$SOURCE_YML" > "$TEMP_FILE"
else
    awk -v verbose="$VERBOSE" '
    function trim(s) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        gsub(/^["\047]|["\047]$/, "", s)
        return s
    }
    function xml_esc(s) {
        gsub(/&/, "\\&amp;", s)
        gsub(/</, "\\&lt;", s)
        gsub(/>/, "\\&gt;", s)
        return s
    }
    function log_status(pct, status) {
        if (verbose == 1) printf "[LOG %3d%%] %s\n", pct, status > "/dev/stderr"
        else printf "\rProgress: %3d%% | Status: %-50s", pct, status > "/dev/stderr"
    }
    function emit_tag_val(tag, val, indent) {
        if (tag == "langset") {
            print indent "<langset>"
            print indent "  <string>" xml_esc(val) "</string>"
            print indent "</langset>"
        } else {
            print indent "<" tag ">" xml_esc(val) "</" tag ">"
        }
    }
    function reset_match_state() {
        in_match = 0
        match_label = ""
        match_target = ""
        match_qual = ""
        test_cnt = 0
        ed_cnt = 0
        blk = ""
        sub_key = ""
    }
    function flush_match(   i, k, attrs, vtag, valid_tests) {
        if (in_match == 0) return
        valid_tests = 0
        for (i = 1; i <= test_cnt; i++) {
            if (t_name[i] != "" && t_val_cnt[i] > 0) valid_tests++
        }
        if (valid_tests == 0 && ed_cnt == 0) {
            reset_match_state()
            return
        }
        match_count++

        attrs = ""
        if (match_target != "") attrs = attrs " target=\"" xml_esc(match_target) "\""
        if (match_qual != "")   attrs = attrs " qual=\"" xml_esc(match_qual) "\""
        print "  <match" attrs ">"

        for (i = 1; i <= test_cnt; i++) {
            if (t_name[i] == "" || t_val_cnt[i] == 0) continue
            attrs = " name=\"" xml_esc(t_name[i]) "\""
            if (t_cmp[i] != "")  attrs = attrs " compare=\"" xml_esc(t_cmp[i]) "\""
            if (t_qual[i] != "") attrs = attrs " qual=\"" xml_esc(t_qual[i]) "\""
            print "    <test" attrs ">"
            vtag = (t_type[i] != "" ? t_type[i] : "string")
            for (k = 1; k <= t_val_cnt[i]; k++) {
                emit_tag_val(vtag, t_val[i, k], "      ")
            }
            print "    </test>"
        }

        for (i = 1; i <= ed_cnt; i++) {
            if (e_name[i] == "") continue
            attrs = " name=\"" xml_esc(e_name[i]) "\""
            if (e_mode[i] != "")    attrs = attrs " mode=\"" xml_esc(e_mode[i]) "\""
            if (e_binding[i] != "") attrs = attrs " binding=\"" xml_esc(e_binding[i]) "\""
            print "    <edit" attrs ">"
            vtag = (e_type[i] != "" ? e_type[i] : "string")
            for (k = 1; k <= e_val_cnt[i]; k++) {
                emit_tag_val(vtag, e_val[i, k], "      ")
            }
            print "    </edit>"
        }

        print "  </match>"
        log_status(100, "Flushed match #" match_count ": " match_label)
        reset_match_state()
    }
    BEGIN {
        match_count = 0
        reset_match_state()
        print "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        print "<!DOCTYPE fontconfig SYSTEM \"fonts.dtd\">"
        print "<fontconfig>"
        print "  <!-- Conditional match rules -->"
    }
    {
        gsub(/\r/, "")
        line = $0
        if (line ~ /^[[:space:]]*#/ || line ~ /^[[:space:]]*$/ || line ~ /^[[:space:]]*---idx---/) next

        if (line ~ /^[[:space:]]*-[[:space:]]*match:[[:space:]]*/) {
            flush_match()
            in_match = 1
            sub(/^[[:space:]]*-[[:space:]]*match:[[:space:]]*/, "", line)
            match_label = trim(line)
            next
        }

        if (line ~ /^[[:space:]]*(-[[:space:]]*)?[.]?[[:space:]]*target:[[:space:]]*/) {
            sub(/^[[:space:]]*(-[[:space:]]*)?[.]?[[:space:]]*target:[[:space:]]*/, "", line)
            match_target = trim(line)
            next
        }
        if (line ~ /^[[:space:]]*(-[[:space:]]*)?[.]?[[:space:]]*qual:[[:space:]]*/) {
            sub(/^[[:space:]]*(-[[:space:]]*)?[.]?[[:space:]]*qual:[[:space:]]*/, "", line)
            if (blk == "test" && test_cnt > 0) t_qual[test_cnt] = trim(line)
            else match_qual = trim(line)
            next
        }

        if (line ~ /^[[:space:]]*(-[[:space:]]*)?test:[[:space:]]*$/) {
            blk = "test"
            sub_key = ""
            test_cnt++
            t_name[test_cnt] = ""
            t_cmp[test_cnt] = ""
            t_qual[test_cnt] = ""
            t_type[test_cnt] = "string"
            t_val_cnt[test_cnt] = 0
            next
        }

        if (line ~ /^[[:space:]]*(-[[:space:]]*)?ed:[[:space:]]*$/) {
            blk = "ed"
            sub_key = ""
            ed_cnt++
            e_name[ed_cnt] = ""
            e_mode[ed_cnt] = ""
            e_binding[ed_cnt] = ""
            e_type[ed_cnt] = "string"
            e_val_cnt[ed_cnt] = 0
            next
        }

        if (blk == "test" && test_cnt > 0) {
            if (line ~ /^[[:space:]]*[.-][[:space:]]*name:[[:space:]]*/) {
                sub(/^[[:space:]]*[.-][[:space:]]*name:[[:space:]]*/, "", line)
                t_name[test_cnt] = trim(line)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*[.-][[:space:]]*cmp:[[:space:]]*/) {
                sub(/^[[:space:]]*[.-][[:space:]]*cmp:[[:space:]]*/, "", line)
                t_cmp[test_cnt] = trim(line)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*(const|string|bool|int|double|langset):[[:space:]]*$/) {
                sub_key = trim(line); sub(/:[[:space:]]*$/, "", sub_key)
                t_type[test_cnt] = sub_key
            } else if (line ~ /^[[:space:]]*(const|string|bool|int|double|langset):[[:space:]]+/) {
                tmp = line
                sub(/^[[:space:]]*/, "", tmp)
                sub_key = tmp; sub(/:.*$/, "", sub_key)
                sub(/^[^:]+:[[:space:]]*/, "", tmp)
                t_type[test_cnt] = sub_key
                t_val_cnt[test_cnt]++
                t_val[test_cnt, t_val_cnt[test_cnt]] = trim(tmp)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*-[[:space:]]+/ && sub_key != "") {
                sub(/^[[:space:]]*-[[:space:]]+/, "", line)
                t_val_cnt[test_cnt]++
                t_val[test_cnt, t_val_cnt[test_cnt]] = trim(line)
            }
        } else if (blk == "ed" && ed_cnt > 0) {
            if (line ~ /^[[:space:]]*[.-][[:space:]]*name:[[:space:]]*/) {
                sub(/^[[:space:]]*[.-][[:space:]]*name:[[:space:]]*/, "", line)
                e_name[ed_cnt] = trim(line)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*[.-][[:space:]]*mode:[[:space:]]*/) {
                sub(/^[[:space:]]*[.-][[:space:]]*mode:[[:space:]]*/, "", line)
                e_mode[ed_cnt] = trim(line)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*[.-][[:space:]]*binding:[[:space:]]*/) {
                sub(/^[[:space:]]*[.-][[:space:]]*binding:[[:space:]]*/, "", line)
                e_binding[ed_cnt] = trim(line)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*(const|string|bool|int|double|langset):[[:space:]]*$/) {
                sub_key = trim(line); sub(/:[[:space:]]*$/, "", sub_key)
                e_type[ed_cnt] = sub_key
            } else if (line ~ /^[[:space:]]*(const|string|bool|int|double|langset):[[:space:]]+/) {
                tmp = line
                sub(/^[[:space:]]*/, "", tmp)
                sub_key = tmp; sub(/:.*$/, "", sub_key)
                sub(/^[^:]+:[[:space:]]*/, "", tmp)
                e_type[ed_cnt] = sub_key
                e_val_cnt[ed_cnt]++
                e_val[ed_cnt, e_val_cnt[ed_cnt]] = trim(tmp)
                sub_key = ""
            } else if (line ~ /^[[:space:]]*-[[:space:]]+/ && sub_key != "") {
                sub(/^[[:space:]]*-[[:space:]]+/, "", line)
                e_val_cnt[ed_cnt]++
                e_val[ed_cnt, e_val_cnt[ed_cnt]] = trim(line)
            }
        }
    }
    END {
        flush_match()
        print "</fontconfig>"
        log_status(100, "Processing complete!")
        if (verbose != 1) printf "\n" > "/dev/stderr"
    }
    ' "$SOURCE_YML" > "$TEMP_FILE"
fi

mv "$TEMP_FILE" "$DIST_CONF"
printf "Done: Config generated successfully at '%s' (mode: %s).\n" "$DIST_CONF" "$MODE"
