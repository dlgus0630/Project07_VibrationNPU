"""spec/test_*.py가 함께 쓰는 도우미 : 시험용 사양 읽기와 한 줄 바꾸기, 생성기 실행, 생성된 Python 모듈 읽기, 도구 찾기.

시험의 임시 파일은 저장소의 build/spec_test/ 아래에 만들고 시험이 끝나면 지운다(build/는 Git 제외 폴더다).
이 파일은 시험이 아니다(이름이 test_로 시작하지 않아 unittest discover가 모으지 않는다).
"""
from pathlib import Path
import importlib.util
import shutil
import subprocess
import sys
import tempfile


REPO = Path(__file__).resolve().parents[1]
SPEC_DIR = REPO / 'spec'
GENERATOR = SPEC_DIR / 'gen_spec.py'
REAL_SPEC = SPEC_DIR / 'accel_spec.toml'
SMALL_SPEC = SPEC_DIR / 'test_specs' / 'small.toml'
BUILD_ROOT = REPO / 'build' / 'spec_test'
OSS_BIN = Path.home() / 'tools/oss-cad-suite-20261211/oss-cad-suite/bin'
VIVADO_BIN = Path('/tools/Xilinx/Vivado/2024.2/bin')

_loaded_modules = 0


def work_dir():
    """build/spec_test/ 아래의 임시 폴더 (with 문으로 쓰면 끝날 때 지운다)."""
    BUILD_ROOT.mkdir(parents=True, exist_ok=True)
    return tempfile.TemporaryDirectory(dir=BUILD_ROOT)


def small_spec_text():
    """시험용 사양 spec/test_specs/small.toml의 글."""
    return SMALL_SPEC.read_text(encoding='utf-8')


def replace_once(text, old, new):
    """text에 꼭 한 번 나오는 old를 new로 바꾼다. 한 번이 아니면 시험 준비 오류로 멈춘다."""
    count = text.count(old)
    if count != 1:
        raise AssertionError(f'바꿀 글 {old!r}이 {count}번 나온다 (한 번이어야 한다)')
    return text.replace(old, new)


def write_spec(folder, text, name='small.toml'):
    """사양 글을 folder/name에 쓰고 경로를 돌려준다."""
    path = Path(folder) / name
    path.write_text(text, encoding='utf-8')
    return path


def run_generator(*arguments):
    """생성기를 명령줄로 돌린다. CompletedProcess(종료 코드, 표준 출력, 표준 오류)를 돌려준다."""
    command = [sys.executable, '-B', str(GENERATOR)]
    for argument in arguments:
        command.append(str(argument))
    return subprocess.run(command, capture_output=True, text=True, cwd=REPO, timeout=60)


def generate(folder, spec_text):
    """spec_text를 folder/small.toml로 쓰고 folder/out에 생성한다. 생성물 폴더를 돌려준다. 실패하면 멈춘다."""
    spec_path = write_spec(folder, spec_text)
    out_dir = Path(folder) / 'out'
    result = run_generator('--spec', spec_path, '--out', out_dir)
    if result.returncode != 0:
        raise AssertionError(f'생성 실패 (종료 코드 {result.returncode}) : {result.stderr}')
    return out_dir


def load_generated_module(out_dir):
    """생성된 accel_spec.py를 읽은 모듈. 시험마다 다른 이름으로 읽어 서로 섞이지 않게 한다."""
    global _loaded_modules
    _loaded_modules += 1
    name = f'generated_accel_spec_{_loaded_modules}'
    module_spec = importlib.util.spec_from_file_location(name, Path(out_dir) / 'accel_spec.py')
    module = importlib.util.module_from_spec(module_spec)
    sys.modules[name] = module
    module_spec.loader.exec_module(module)
    return module


def find_tool(name, preferred_folder):
    """도구 경로 : preferred_folder에 있으면 그것, 없으면 PATH에서. 없으면 None."""
    candidate = Path(preferred_folder) / name
    if candidate.is_file():
        return str(candidate)
    return shutil.which(name)


def verilator_path():
    """Verilator 경로 (OSS CAD Suite 먼저). 없으면 None."""
    return find_tool('verilator', OSS_BIN)


def xvlog_path():
    """Vivado xvlog 경로. 없으면 None."""
    return find_tool('xvlog', VIVADO_BIN)


def cc_path():
    """C 컴파일러 cc 경로. 없으면 None."""
    return shutil.which('cc')
