"""ごみ箱へ移す。移せないときに、Windowsが代わりに完全に消すことを必ず防ぐ（DSN-0098）。"""

import ctypes
from ctypes import POINTER, wintypes
from pathlib import Path
from typing import Any

import comtypes
from comtypes import COMMETHOD, GUID, HRESULT, IUnknown

from domain.failure import Failure
from infrastructure.log import record

# 画面を出さない（SILENT | NOCONFIRMATION | NOCONFIRMMKDIR | NOERRORUI）、元に戻せる、ごみ箱へ、失敗したらすぐやめる
_FLAGS = 0x4 | 0x10 | 0x200 | 0x400 | 0x40 | 0x00080000 | 0x00100000
_RECYCLABLE = 0x80  # TSF_DELETE_RECYCLE_IF_POSSIBLE。ごみ箱のない場所では付かない
_OK, _ABORT = 0, ctypes.c_long(0x80004004).value

_Item = POINTER(IUnknown)
_Text = wintypes.LPCWSTR
_Flags = wintypes.DWORD
_FILE_OPERATION = GUID("{3AD05575-8857-4850-9277-11B85BDB8E09}")
_SHELL_ITEM = GUID("{43826D1E-E718-42EE-BC55-A1E261C37BFE}")


def _method(name: str, *types: Any) -> Any:
    return COMMETHOD([], HRESULT, name, *((["in"], kind) for kind in types))


class _ProgressSink(IUnknown):  # type: ignore[misc] # comtypesには型がない
    _iid_ = GUID("{04B0F1A7-9490-44BC-96E1-4296A31252E2}")
    _methods_ = (
        _method("StartOperations"),
        _method("FinishOperations", HRESULT),
        _method("PreRenameItem", _Flags, _Item, _Text),
        _method("PostRenameItem", _Flags, _Item, _Text, HRESULT, _Item),
        _method("PreMoveItem", _Flags, _Item, _Item, _Text),
        _method("PostMoveItem", _Flags, _Item, _Item, _Text, HRESULT, _Item),
        _method("PreCopyItem", _Flags, _Item, _Item, _Text),
        _method("PostCopyItem", _Flags, _Item, _Item, _Text, HRESULT, _Item),
        _method("PreDeleteItem", _Flags, _Item),
        _method("PostDeleteItem", _Flags, _Item, HRESULT, _Item),
        _method("PreNewItem", _Flags, _Item, _Text),
        _method("PostNewItem", _Flags, _Item, _Text, _Text, wintypes.DWORD, HRESULT, _Item),
        _method("UpdateProgress", wintypes.UINT, wintypes.UINT),
        _method("ResetTimer"),
        _method("PauseTimer"),
        _method("ResumeTimer"),
    )


_ProgressSink.__name__ = "IFileOperationProgressSink"


class _FileOperation(IUnknown):  # type: ignore[misc] # comtypesには型がない
    """使わないものも、呼び出しの並びを合わせるために名前だけ置く。"""

    _iid_ = GUID("{947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8}")
    _methods_ = (
        _method("Advise"),
        _method("Unadvise"),
        _method("SetOperationFlags", _Flags),
        _method("SetProgressMessage"),
        _method("SetProgressDialog"),
        _method("SetProperties"),
        _method("SetOwnerWindow"),
        _method("ApplyPropertiesToItem"),
        _method("ApplyPropertiesToItems"),
        _method("RenameItem"),
        _method("RenameItems"),
        _method("MoveItem"),
        _method("MoveItems"),
        _method("CopyItem"),
        _method("CopyItems"),
        _method("DeleteItem", _Item, POINTER(_ProgressSink)),
        _method("DeleteItems"),
        _method("NewItem"),
        _method("PerformOperations"),
        COMMETHOD([], HRESULT, "GetAnyOperationsAborted", (["out"], POINTER(wintypes.BOOL))),
    )


class KeepUnlessRecyclable(comtypes.COMObject):  # type: ignore[misc] # comtypesには型がない
    """消す直前にWindowsが呼ぶ。ごみ箱に入らないと分かったら、消すのをやめさせる。"""

    _com_interfaces_ = (_ProgressSink,)

    def IFileOperationProgressSink_StartOperations(self, this: Any) -> int:
        return _OK

    def IFileOperationProgressSink_FinishOperations(self, this: Any, result: int) -> int:
        return _OK

    def IFileOperationProgressSink_PreDeleteItem(self, this: Any, flags: int, item: Any) -> int:
        return _OK if flags & _RECYCLABLE else _ABORT

    def IFileOperationProgressSink_PostDeleteItem(
        self, this: Any, flags: int, item: Any, result: int, created: Any
    ) -> int:
        return _OK

    def IFileOperationProgressSink_UpdateProgress(self, this: Any, total: int, done: int) -> int:
        return _OK


def move_to_trash(path: Path) -> None:
    """フォルダごと移す。移せなければ、消さずに伝える。どのスレッドから呼んでもよい。"""
    comtypes.CoInitializeEx(comtypes.COINIT_APARTMENTTHREADED)
    try:
        _recycle(path)
    except (OSError, comtypes.COMError) as error:
        record("trash", error)
        raise Failure("trash_failed") from error
    finally:
        comtypes.CoUninitialize()
    if path.exists():
        raise Failure("trash_failed")


def _recycle(path: Path) -> None:
    item = _Item()
    ctypes.oledll.shell32.SHCreateItemFromParsingName(
        str(path.resolve()), None, ctypes.byref(_SHELL_ITEM), ctypes.byref(item)
    )
    operation = comtypes.CoCreateInstance(_FILE_OPERATION, interface=_FileOperation)
    operation.SetOperationFlags(_FLAGS)
    operation.DeleteItem(item, KeepUnlessRecyclable())
    operation.PerformOperations()
    if operation.GetAnyOperationsAborted():
        raise Failure("trash_failed")
