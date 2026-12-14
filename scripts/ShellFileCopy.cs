using System;
using System.Runtime.InteropServices;

public static class ShellFileCopy
{
    // Keep the native IFileOperation method order for COM interop.
    [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperation
    {
        void Advise(IntPtr sink, out uint cookie);
        void Unadvise(uint cookie);
        void SetOperationFlags(uint flags);
        void SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string message);
        void SetProgressDialog(IntPtr dialog);
        void SetProperties(IntPtr properties);
        void SetOwnerWindow(IntPtr window);
        void ApplyPropertiesToItem(IntPtr item);
        void ApplyPropertiesToItems(IntPtr items);
        void RenameItem(IntPtr item, [MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr sink);
        void RenameItems(IntPtr items, [MarshalAs(UnmanagedType.LPWStr)] string name);
        void MoveItem(IntPtr item, IntPtr destination, [MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr sink);
        void MoveItems(IntPtr items, IntPtr destination);
        void CopyItem(IntPtr item, IntPtr destination, [MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr sink);
        void CopyItems(IntPtr items, IntPtr destination);
        void DeleteItem(IntPtr item, IntPtr sink);
        void DeleteItems(IntPtr items);
        void NewItem(IntPtr destination, uint attributes, [MarshalAs(UnmanagedType.LPWStr)] string name, [MarshalAs(UnmanagedType.LPWStr)] string template, IntPtr sink);
        void PerformOperations();
        void GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid, out IntPtr item);

    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int SHGetIDListFromObject([MarshalAs(UnmanagedType.IUnknown)] object obj, out IntPtr pidl);

    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int SHCreateItemFromIDList(IntPtr pidl, ref Guid iid, out IntPtr item);

    private static IntPtr OpenItem(object value, Guid itemId)
    {
        IntPtr item;
        var path = value as string;
        if (path != null)
        {
            Marshal.ThrowExceptionForHR(SHCreateItemFromParsingName(path, IntPtr.Zero, ref itemId, out item));
        }
        else
        {
            // Portable device folders resolve through their Shell item IDs.
            IntPtr pidl;
            Marshal.ThrowExceptionForHR(SHGetIDListFromObject(value, out pidl));
            try
            {
                Marshal.ThrowExceptionForHR(SHCreateItemFromIDList(pidl, ref itemId, out item));
            }
            finally
            {
                Marshal.FreeCoTaskMem(pidl);
            }
        }
        return item;
    }

    public static void Copy(object source, object destination)
    {
        var itemId = new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
        IntPtr from = IntPtr.Zero;
        IntPtr to = IntPtr.Zero;
        IFileOperation operation = null;
        try
        {
            from = OpenItem(source, itemId);
            to = OpenItem(destination, itemId);
            var operationClass = Type.GetTypeFromCLSID(new Guid("3AD05575-8857-4850-9277-11B85BDB8E09"));
            operation = (IFileOperation)Activator.CreateInstance(operationClass);
            const uint Silent = 0x0004;
            const uint NoConfirmation = 0x0010;
            const uint NoErrorUi = 0x0400;
            const uint EarlyFailure = 0x00100000;
            operation.SetOperationFlags(Silent | NoConfirmation | NoErrorUi | EarlyFailure);
            operation.CopyItem(from, to, null, IntPtr.Zero);
            operation.PerformOperations();
            bool aborted;
            operation.GetAnyOperationsAborted(out aborted);
            if (aborted)
            {
                throw new InvalidOperationException("Windows stopped the file copy.");
            }
        }
        finally
        {
            if (operation != null) Marshal.ReleaseComObject(operation);
            if (to != IntPtr.Zero) Marshal.Release(to);
            if (from != IntPtr.Zero) Marshal.Release(from);
        }
    }
}
