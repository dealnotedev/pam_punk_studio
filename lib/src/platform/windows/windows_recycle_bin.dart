import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Moves one file to the Windows Recycle Bin.
Future<void> recycleVideoFile(String path) async {
  if (!Platform.isWindows) {
    throw UnsupportedError('The Windows Recycle Bin is unavailable.');
  }
  if (path.isEmpty || path.contains('\u0000')) {
    throw FileSystemException('Invalid video path', path);
  }

  final absolutePath = File(path).absolute.path;
  if (await FileSystemEntity.type(absolutePath, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FileSystemException('Video file unavailable', absolutePath);
  }
  await Isolate.run(() => _recycle(absolutePath));
}

void _recycle(String path) {
  final initialized = CoInitializeEx(COINIT_APARTMENTTHREADED);
  if (initialized.isError) throw WindowsException(initialized);

  try {
    using((arena) {
      final source = arena.using(
        SHCreateItemFromParsingName<IShellItem>(arena.pcwstr(path), null),
        _release,
      );
      // Shell folders and non-filesystem items must stay outside this action.
      final attributes = source.getAttributes(SFGAO_FILESYSTEM | SFGAO_FOLDER);
      final parent = attributes == SFGAO_FILESYSTEM ? source.getParent() : null;
      if (parent == null) {
        throw FileSystemException('Video file unavailable', path);
      }
      arena.using(parent, _release);
      final bin = arena.using(_openRecycleBin(arena), _release);
      ComInterface.register<_TransferSource>(const _TransferSourceCompanion());
      final transfer = arena.using(
        parent.bindToHandler<_TransferSource>(
          null,
          _transferHandler.toNative(allocator: arena),
        ),
        _release,
      );
      transfer.recycleItem(source, bin, path, arena);
    });
  } finally {
    CoUninitialize();
  }
}

void _release(IUnknown item) => item.release();

IShellItem _openRecycleBin(Arena arena) {
  final result = arena<VTablePointer>();
  final status = HRESULT(
    _getKnownFolderItem(
      FOLDERID_RecycleBinFolder.toNative(allocator: arena),
      0,
      nullptr,
      IID_IShellItem.toNative(allocator: arena),
      result,
    ),
  );
  if (status.isError) throw WindowsException(status);
  return IShellItem(result.value);
}

final _getKnownFolderItem = DynamicLibrary.open('shell32.dll')
    .lookupFunction<
      Int32 Function(
        Pointer<GUID>,
        Uint32,
        Pointer<Void>,
        Pointer<GUID>,
        Pointer<VTablePointer>,
      ),
      int Function(
        Pointer<GUID>,
        int,
        Pointer<Void>,
        Pointer<GUID>,
        Pointer<VTablePointer>,
      )
    >('SHGetKnownFolderItem');

final _transferHandler = GUID('D5E346A1-F753-4932-B403-4574800E2498');
final _transferSourceIid = GUID('00ADB003-BDE9-45C6-8E29-D09F9353E108');

final class _TransferSourceCompanion extends ComCompanion<_TransferSource> {
  const _TransferSourceCompanion();

  @override
  GUID get iid => _transferSourceIid;

  @override
  _TransferSource Function(VTablePointer) get fromPointer =>
      _TransferSource.new;
}

typedef _RecycleItemNative = Int32 Function(
  VTablePointer,
  VTablePointer,
  VTablePointer,
  Uint32,
  Pointer<VTablePointer>,
);

final class _TransferSource extends IUnknown {
  _TransferSource(super.ptr);

  void recycleItem(
    IShellItem source,
    IShellItem bin,
    String path,
    Arena arena,
  ) {
    // ITransferSource::RecycleItem is slot 8 in the Windows SDK vtable.
    // It returns the item in the bin. RemoveItem is a separate operation.
    final recycle = ptr.value
        .cast<Pointer<NativeFunction<_RecycleItemNative>>>()[8]
        .asFunction<
          int Function(
            VTablePointer,
            VTablePointer,
            VTablePointer,
            int,
            Pointer<VTablePointer>,
          )
        >();
    final output = arena<VTablePointer>();
    final status = HRESULT(recycle(ptr, source.ptr, bin.ptr, 0, output));
    if (status.isError) throw WindowsException(status);
    if (output.value == nullptr) {
      throw FileSystemException('Windows did not recycle the video', path);
    }
    IShellItem(output.value).release();
  }
}
