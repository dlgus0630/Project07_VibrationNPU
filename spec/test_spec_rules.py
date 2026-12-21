"""gen_spec.py 시험 : 값 없음 거부, 형식 오류, 폭 규칙의 경계, 워드 경계, 주소 맵(창 겹침·정렬, 레지스터), 값 규칙.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s spec -p 'test_*.py' -v
사례마다 시험용 사양(spec/test_specs/small.toml)의 한 줄을 바꿔 build/spec_test/ 아래 임시 폴더에 쓰고 생성기를 돌린다.
시험의 값은 시험 안에서만 쓰는 작은 값이다. 1-1 값이 아니다.
"""
from pathlib import Path
import tomllib
import unittest

import gen_spec
from spec_test_helpers import (
    REAL_SPEC,
    SMALL_SPEC,
    generate,
    load_generated_module,
    replace_once,
    run_generator,
    small_spec_text,
    work_dir,
    write_spec,
)


def run_with_text(folder, spec_text):
    """spec_text를 folder/small.toml로 쓰고 folder/out으로 생성기를 돌린다. (결과, 생성물 폴더)를 돌려준다."""
    spec_path = write_spec(folder, spec_text)
    out_dir = Path(folder) / 'out'
    result = run_generator('--spec', spec_path, '--out', out_dir)
    return result, out_dir


class PendingValueTest(unittest.TestCase):
    """값 없음 표시("[미정] …")가 남으면 종료 코드 3, 빠진 값 목록, 생성물 없음."""

    def test_real_spec_lists_every_pending_value_and_writes_nothing(self):
        # 준비 : 실제 사양. 값 항목 26개(range 10, hardware 9, buffer 5, heartbeat 2)가 모두 [미정]이다
        with work_dir() as folder:
            out_dir = Path(folder) / 'out'
            # 실행
            result = run_generator('--spec', REAL_SPEC, '--out', out_dir)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_PENDING)
            self.assertIn('값 없음 26개', result.stderr)
            self.assertIn('range.layers_max : 층 수 최댓값 (REQ-05) : [미정] 1-1', result.stderr)
            self.assertIn('range.stride_set', result.stderr)
            self.assertIn('hardware.pe_count', result.stderr)
            self.assertIn('hardware.mult_width : 배율 폭 W_M (CA8, CA17) : [미정] 1-1·2단계', result.stderr)
            self.assertIn('buffer.weight_depth', result.stderr)
            self.assertIn('heartbeat.timeout_us', result.stderr)
            self.assertIn('[미정] 3단계', result.stderr)
            self.assertNotIn('사양 오류', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_one_pending_value_is_named(self):
        # 준비 : 시험용 사양의 K_max 하나만 [미정]으로
        text = replace_once(small_spec_text(), 'k_max = 60', 'k_max = "[미정] 1-1"')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_PENDING)
            self.assertIn('값 없음 1개', result.stderr)
            self.assertIn('range.k_max : 누산 항 수 최댓값 K_max (REQ-05, CA9) : [미정] 1-1', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_pending_stride_set_is_named(self):
        # 준비 : 목록 항목도 같은 표시를 쓴다
        text = replace_once(small_spec_text(), 'stride_set = [1, 2, 4]', 'stride_set = "[미정] 1-1"')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_PENDING)
            self.assertIn('range.stride_set', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_misspelled_mark_is_a_format_error(self):
        # 준비 : 표시를 잘못 적으면 값 없음이 아니라 정수가 아닌 값이다
        text = replace_once(small_spec_text(), 'k_max = 60', 'k_max = "[mi정] 1-1"')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('[range].k_max : 정수여야 한다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_removed_key_is_a_format_error(self):
        # 준비 : 키를 지우면 값 없음이 아니라 형식 오류다 (값 없음은 표시로 적는다)
        text = replace_once(small_spec_text(), 'macs_max = 20000', '# macs_max 지움')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('[range] : 키 macs_max가 없다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_format_error_wins_over_pending(self):
        # 준비 : 값 없음 하나와 형식 오류 하나
        text = replace_once(small_spec_text(), 'k_max = 60', 'k_max = "[미정] 1-1"')
        text = replace_once(text, 'macs_max = 20000', 'macs_max = -1')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인 : 둘 다 적고 종료 코드는 1
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('macs_max : -1', result.stderr)
            self.assertIn('range.k_max', result.stderr)
            self.assertFalse(out_dir.exists())


class TestSpecStructureTest(unittest.TestCase):
    """시험용 사양의 구조가 실제 사양과 같은지 (값 항목만 다르다)."""

    def test_small_spec_has_the_real_structure(self):
        # 준비
        real = tomllib.loads(REAL_SPEC.read_text(encoding='utf-8'))
        small = tomllib.loads(SMALL_SPEC.read_text(encoding='utf-8'))
        # 확인 : 값 항목 구역은 키가 같고, 나머지는 통째로 같다
        for section in ('range', 'hardware', 'buffer', 'heartbeat'):
            self.assertEqual(sorted(real[section]), sorted(small[section]), section)
            del real[section]
            del small[section]
        self.assertEqual(real, small)

    def test_small_spec_says_it_holds_test_values(self):
        self.assertIn('시험용 값이며 설계값이 아니다', small_spec_text())

    def test_small_spec_generates(self):
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, small_spec_text())
            self.assertEqual(result.returncode, gen_spec.EXIT_OK, result.stderr)
            self.assertTrue((out_dir / 'accel_spec_pkg.sv').is_file())
            self.assertTrue((out_dir / 'accel_spec.py').is_file())
            self.assertTrue((out_dir / 'accel_spec.h').is_file())


class WidthRuleTest(unittest.TestCase):
    """폭 규칙 count, index, code의 2^k 경계 (k = 3). 생성된 필드 폭으로도 본다."""

    def test_count_width_at_power_of_two_boundary(self):
        # count : 0 ~ 최댓값을 담는 ⌈log2(최댓값 + 1)⌉
        self.assertEqual(gen_spec.count_width(7), 3)     # 2^3 − 1 : 111
        self.assertEqual(gen_spec.count_width(8), 4)     # 2^3     : 1000
        self.assertEqual(gen_spec.count_width(9), 4)     # 2^3 + 1 : 1001
        self.assertEqual(gen_spec.count_width(1), 1)
        self.assertEqual(gen_spec.count_width(0), 1)     # 최소 1비트 (kernel_max = 1이면 pad 최댓값 0)

    def test_index_width_at_power_of_two_boundary(self):
        # index : 0 ~ 깊이 − 1을 담는 ⌈log2(깊이)⌉
        self.assertEqual(gen_spec.index_width(7), 3)     # 0 ~ 6
        self.assertEqual(gen_spec.index_width(8), 3)     # 0 ~ 7
        self.assertEqual(gen_spec.index_width(9), 4)     # 0 ~ 8
        self.assertEqual(gen_spec.index_width(1), 1)     # 최소 1비트

    def test_code_width(self):
        self.assertEqual(gen_spec.code_width(2), 2)      # CONV1D 0, FC 1, GAP 2
        self.assertEqual(gen_spec.code_width(3), 2)      # 버퍼 0 ~ 3
        self.assertEqual(gen_spec.code_width(4), 3)      # ERR_INFO 원인 0 ~ 4
        self.assertEqual(gen_spec.code_width(1), 1)      # 없음 / ReLU

    def test_a_min_formula(self):
        # CA9 : A_min = ⌊log2 K_max⌋ + 16. 0-2의 26비트는 K ≤ 2,047과 같다
        self.assertEqual(gen_spec.min_acc_width(2047), 26)
        self.assertEqual(gen_spec.min_acc_width(2048), 27)
        self.assertEqual(gen_spec.min_acc_width(60), 21)

    def test_channel_fields_follow_count_rule_15(self):
        # 준비 : 층 채널 최댓값 15 = 2^4 − 1 → out_ch 폭 4. in_ch는 max(입력 채널 3, 15) = 15 → 4
        text = replace_once(small_spec_text(), 'layer_channels_max = 12', 'layer_channels_max = 15')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.DESC_OUT_CH_W, 4)
            self.assertEqual(module.DESC_IN_CH_W, 4)

    def test_channel_fields_follow_count_rule_16(self):
        # 준비 : 16 = 2^4 → 5비트
        text = replace_once(small_spec_text(), 'layer_channels_max = 12', 'layer_channels_max = 16')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.DESC_OUT_CH_W, 5)
            self.assertEqual(module.DESC_IN_CH_W, 5)
            self.assertEqual(module.DESC_OUT_CH_LSB, 5)   # 워드 1 : in_ch [4:0], out_ch [9:5]

    def test_channel_fields_follow_count_rule_17(self):
        # 준비 : 17 = 2^4 + 1 → 5비트
        text = replace_once(small_spec_text(), 'layer_channels_max = 12', 'layer_channels_max = 17')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.DESC_OUT_CH_W, 5)

    def test_offset_field_follows_index_rule_511(self):
        # 준비 : 활성화 깊이 511 = 2^9 − 1 → 주소 0 ~ 510, 9비트. 층 출력 텐서 최댓값 480 이상이라 규칙은 지킨다
        text = replace_once(small_spec_text(), 'activation_depth = 512', 'activation_depth = 511')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.DESC_SRC_OFF_W, 9)
            self.assertEqual(module.ACTIVATION_ADDR_W, 9)

    def test_offset_field_follows_index_rule_512(self):
        # 준비 : 512 = 2^9 → 주소 0 ~ 511, 9비트 (시험용 사양 그대로)
        with work_dir() as folder:
            module = load_generated_module(generate(folder, small_spec_text()))
            self.assertEqual(module.DESC_SRC_OFF_W, 9)
            self.assertEqual(module.DESC_DST_OFF_W, 9)     # max(활성화 512, 결과 16) = 512

    def test_offset_field_follows_index_rule_513(self):
        # 준비 : 513 = 2^9 + 1 → 주소 0 ~ 512, 10비트
        text = replace_once(small_spec_text(), 'activation_depth = 512', 'activation_depth = 513')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.DESC_SRC_OFF_W, 10)

    def test_pad_width_comes_from_kernel_max_minus_one(self):
        # 준비 : kernel_max 9 → pad 최댓값 8 = 2^3 → 4비트, kernel 폭 4비트
        text = replace_once(small_spec_text(), 'kernel_max = 5', 'kernel_max = 9')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.PAD_MAX, 8)
            self.assertEqual(module.DESC_PAD_W, 4)
            self.assertEqual(module.DESC_KERNEL_W, 4)


class WordBoundaryTest(unittest.TestCase):
    """필드가 32비트 워드 경계를 넘지 않는지."""

    def test_overflowing_word_is_rejected(self):
        # 준비 : kernel_max 4096 → kernel 13비트, pad(최댓값 4095) 12비트.
        # 워드 0 : kind 2 + act 1 + last 1 + src 2 + dst 2 + kernel 13 + stride 3 = 24비트, pad가 [35:24]로 넘친다
        text = replace_once(small_spec_text(), 'kernel_max = 5', 'kernel_max = 4096')
        with work_dir() as folder:
            # 실행
            result, out_dir = run_with_text(folder, text)
            # 확인
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('디스크립터 필드 pad : 워드 0의 비트 24 ~ 35', result.stderr)
            self.assertIn('32비트 워드 경계를 넘는다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_field_that_fills_the_word_exactly_is_accepted(self):
        # 준비 : 재양자화 항목 워드 1 = mult 27비트 + shift 5비트(s 최댓값 20) = 32비트 꽉 참
        text = replace_once(small_spec_text(), 'mult_width = 12', 'mult_width = 27')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.RQ_SHIFT_LSB, 27)
            self.assertEqual(module.RQ_SHIFT_W, 5)
            self.assertFalse(hasattr(module, 'RQ_W1_RSVD_MASK'))   # 예약 비트 없음

    def test_one_bit_over_the_word_is_rejected(self):
        # 준비 : mult 28비트 + shift 5비트 = 33비트
        text = replace_once(small_spec_text(), 'mult_width = 12', 'mult_width = 28')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('재양자화 표 항목 필드 shift : 워드 1의 비트 28 ~ 32', result.stderr)

    def test_word_numbers_must_not_skip(self):
        # 준비 : q_off를 워드 6 대신 7에 두면 워드 6이 빈다
        text = replace_once(small_spec_text(), 'word = 6', 'word = 7')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('word 7 — word는 적은 순서대로 0부터 빈 번호 없이 늘어나야 한다', result.stderr)


class AddressMapTest(unittest.TestCase):
    """레지스터 주소와 창 : 자동 배치, 겹침·정렬 거부."""

    def test_auto_placement_by_hand(self):
        # 손 계산 (레지스터 구역 0x100, 창은 적은 순서대로 자기 크기로 정렬) :
        #   DESC    : 층 4 × 간격 8워드 × 4 = 128 B              → [0x100, 0x180)
        #   PERF    : 층 4 × 간격 2워드 × 4 = 32 B               → [0x180, 0x1A0)
        #   RESULT  : 16 B                                        → [0x1A0, 0x1B0)
        #   REQUANT : 항목 48 × 간격 2워드 × 4 = 384 B → 512 B    → [0x200, 0x400)
        #   WEIGHT  : 2048 B                                      → [0x800, 0x1000)
        #   맵 끝 0x1000 → 주소 폭 12
        with work_dir() as folder:
            module = load_generated_module(generate(folder, small_spec_text()))
            self.assertEqual(module.DESC_WORDS, 7)
            self.assertEqual(module.DESC_STRIDE_WORDS, 8)
            self.assertEqual(module.WIN_DESC_BASE, 0x100)
            self.assertEqual(module.WIN_DESC_SIZE, 0x80)
            self.assertEqual(module.WIN_PERF_BASE, 0x180)
            self.assertEqual(module.WIN_PERF_SIZE, 0x20)
            self.assertEqual(module.WIN_RESULT_BASE, 0x1A0)
            self.assertEqual(module.WIN_RESULT_SIZE, 0x10)
            self.assertEqual(module.WIN_REQUANT_BASE, 0x200)
            self.assertEqual(module.WIN_REQUANT_SIZE, 0x200)
            self.assertEqual(module.WIN_REQUANT_USED, 384)
            self.assertEqual(module.WIN_WEIGHT_BASE, 0x800)
            self.assertEqual(module.WIN_WEIGHT_SIZE, 0x800)
            self.assertEqual(module.AXI_ADDR_W, 12)
            self.assertEqual(module.REG_HW_ID, 0x000)
            self.assertEqual(module.REG_CTRL, 0x004)
            self.assertEqual(module.REG_RD_RATE, 0x058)

    def test_overlapping_windows_are_rejected(self):
        # 준비 : PERF를 DESC 자리 0x100에 둔다
        text = replace_once(small_spec_text(), 'name = "PERF"\nbase = "auto"', 'name = "PERF"\nbase = 0x100')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('창 DESC [0x100, 0x180)과 창 PERF [0x100, 0x120)이 겹친다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_misaligned_window_is_rejected(self):
        # 준비 : WEIGHT(2048 B)를 0x400에 둔다. 겹치지는 않지만 크기로 정렬되지 않았다
        text = replace_once(small_spec_text(), 'name = "WEIGHT"\nbase = "auto"', 'name = "WEIGHT"\nbase = 0x400')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('창 WEIGHT : 시작 주소 0x400가 크기 0x800로 정렬되지 않았다', result.stderr)
            self.assertNotIn('겹친다', result.stderr)

    def test_window_inside_register_block_is_rejected(self):
        # 준비 : DESC(128 B)를 0x080에 둔다. 정렬은 맞지만 레지스터 구역 안이다
        text = replace_once(small_spec_text(), 'name = "DESC"\nbase = "auto"', 'name = "DESC"\nbase = 0x080')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('창 DESC : [0x80, 0x100)가 레지스터 구역 [0, 0x100)과 겹친다', result.stderr)

    def test_explicit_aligned_base_is_used(self):
        # 준비 : WEIGHT를 0x1000에 둔다 → 맵 끝 0x1800, 주소 폭 13
        text = replace_once(small_spec_text(), 'name = "WEIGHT"\nbase = "auto"', 'name = "WEIGHT"\nbase = 0x1000')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.WIN_WEIGHT_BASE, 0x1000)
            self.assertEqual(module.AXI_ADDR_W, 13)

    def test_shared_register_offset_is_rejected(self):
        # 준비 : STATUS를 CTRL 주소 0x004에
        text = replace_once(small_spec_text(), 'offset = 0x008', 'offset = 0x004')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('레지스터 STATUS : 주소 0x004를 CTRL와 함께 쓴다', result.stderr)

    def test_unaligned_register_offset_is_rejected(self):
        text = replace_once(small_spec_text(), 'offset = 0x00C', 'offset = 0x00E')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('레지스터 IRQ_STATUS : 주소 0x00e가 4바이트로 정렬되지 않았다', result.stderr)

    def test_overlapping_register_fields_are_rejected(self):
        # 준비 : ERR_INFO.LAYER를 비트 2로 옮기면 CAUSE(비트 0 ~ 2)와 겹친다
        text = replace_once(small_spec_text(), 'name = "LAYER"\nlsb = 16', 'name = "LAYER"\nlsb = 2')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('레지스터 ERR_INFO.LAYER : 비트 2를 CAUSE와 함께 쓴다', result.stderr)


class ValueRuleTest(unittest.TestCase):
    """값끼리의 규칙 : CA9 bias 폭과 A_min, CA10 s 최댓값, R, 버퍼 하한, heartbeat, 규칙 이름과 번호."""

    def test_bias_wider_than_accumulator_is_rejected(self):
        # 준비 : bias 폭 25 > A 24
        text = replace_once(small_spec_text(), 'bias_width = 20', 'bias_width = 25')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('hardware.bias_width 25 > acc_width 24 : CA9·CA17은 bias 폭 ≤ A다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_bias_as_wide_as_accumulator_is_accepted(self):
        text = replace_once(small_spec_text(), 'bias_width = 20', 'bias_width = 24')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.RQ_BIAS_W, 24)

    def test_accumulator_below_a_min_is_rejected(self):
        # 준비 : K_max 60 → A_min = ⌊log2 60⌋ + 16 = 5 + 16 = 21. A = 20
        text = replace_once(small_spec_text(), 'acc_width = 24', 'acc_width = 20')
        text = replace_once(text, 'bias_width = 20', 'bias_width = 16')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('hardware.acc_width 20 < A_min 21', result.stderr)

    def test_accumulator_at_a_min_is_accepted(self):
        text = replace_once(small_spec_text(), 'acc_width = 24', 'acc_width = 21')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.ACC_WIDTH, 21)
            self.assertEqual(module.A_MIN, 21)
            self.assertEqual(module.RQ_SUM_W, 34)    # A + 1 + W_M = 21 + 1 + 12

    def test_shift_max_above_a_plus_one_is_rejected(self):
        # 준비 : A 24 → s 최댓값은 25까지. 26
        text = replace_once(small_spec_text(), 'shift_max = 20', 'shift_max = 26')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('hardware.shift_max 26 > A + 1 = 25', result.stderr)

    def test_shift_max_at_a_plus_one_is_accepted(self):
        text = replace_once(small_spec_text(), 'shift_max = 20', 'shift_max = 25')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.SHIFT_MAX, 25)
            self.assertEqual(module.SHIFT_W, 5)

    def test_requant_units_other_than_one_or_n_is_rejected(self):
        # 준비 : N = 4, R = 2
        text = replace_once(small_spec_text(), 'requant_units = 1', 'requant_units = 2')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('hardware.requant_units 2 : 1 또는 N(4)이어야 한다 (CA8)', result.stderr)

    def test_requant_units_equal_to_n_is_accepted(self):
        text = replace_once(small_spec_text(), 'requant_units = 1', 'requant_units = 4')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.REQUANT_UNITS, 4)

    def test_heartbeat_timeout_shorter_than_two_periods_is_rejected(self):
        # 준비 : 주기 1000 µs, 시간 초과 1999 µs < 2 × 1000
        text = replace_once(small_spec_text(), 'timeout_us = 3000', 'timeout_us = 1999')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('heartbeat.timeout_us 1999 < timeout_min_periods 2 × period_us 1000 = 2000', result.stderr)

    def test_heartbeat_timeout_of_exactly_two_periods_is_accepted(self):
        # 준비 : 2000 µs. clk_sys 10 MHz → 20,000 사이클, 15비트
        text = replace_once(small_spec_text(), 'timeout_us = 3000', 'timeout_us = 2000')
        with work_dir() as folder:
            module = load_generated_module(generate(folder, text))
            self.assertEqual(module.HB_TIMEOUT_CYCLES, 20000)
            self.assertEqual(module.HB_CNT_W, 15)

    def test_heartbeat_cycles_must_be_whole(self):
        # 준비 : 3000 µs × 10,000,001 Hz ÷ 10^6 = 30,000.003 사이클
        text = replace_once(small_spec_text(), 'clk_sys_hz = 10_000_000', 'clk_sys_hz = 10_000_001')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('clk_sys 사이클 수가 정수가 아니다', result.stderr)

    def test_ring_shorter_than_input_length_is_rejected(self):
        text = replace_once(small_spec_text(), 'input_ring_depth = 64', 'input_ring_depth = 39')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('buffer.input_ring_depth 39 < input_length_max 40', result.stderr)

    def test_activation_buffer_below_output_tensor_is_rejected(self):
        text = replace_once(small_spec_text(), 'activation_depth = 512', 'activation_depth = 479')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('buffer.activation_depth 479 < output_tensor_max 480', result.stderr)

    def test_weight_buffer_below_weights_max_is_rejected(self):
        text = replace_once(small_spec_text(), 'weight_depth = 2048', 'weight_depth = 1499')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('buffer.weight_depth 1499 < weights_max 1500', result.stderr)

    def test_unapproved_rule_is_rejected(self):
        # 준비 : CA10이 고르지 않은 버림
        text = replace_once(small_spec_text(), 'rounding = { rule = "add_half_shift", decision = "CA10" }',
                            'rounding = { rule = "truncate", decision = "CA10" }')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn("[rules].rounding : 규칙 'truncate'은 받지 않는다", result.stderr)

    def test_wrong_decision_number_is_rejected(self):
        text = replace_once(small_spec_text(), 'rounding = { rule = "add_half_shift", decision = "CA10" }',
                            'rounding = { rule = "add_half_shift", decision = "CA9" }')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('[rules].rounding : 규칙 add_half_shift의 결정 번호는 CA10이다', result.stderr)

    def test_unknown_layer_kind_is_rejected(self):
        # 준비 : 구조 문서에 없는 층 종류를 더한다
        text = replace_once(small_spec_text(), 'GAP = { code = 2, doc = "전역 평균 풀링 (CA14, CA19)" }',
                            'GAP = { code = 2, doc = "전역 평균 풀링 (CA14, CA19)" }\nMAXPOOL = { code = 3, doc = "최대 풀링" }')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('[codes.layer_kind] : 알 수 없는 키 MAXPOOL', result.stderr)

    def test_duplicate_code_is_rejected(self):
        text = replace_once(small_spec_text(), 'GAP = { code = 2', 'GAP = { code = 1')
        with work_dir() as folder:
            result, out_dir = run_with_text(folder, text)
            self.assertEqual(result.returncode, gen_spec.EXIT_SPEC_ERROR)
            self.assertIn('[codes.layer_kind] : GAP과 FC의 번호가 1로 같다', result.stderr)


if __name__ == '__main__':
    unittest.main()
