use std::ffi::c_void;
use std::time::Duration;
use winfsp::filesystem::{FileSecurity, FileSystemContext, OpenFileInfo};
use winfsp::host::{FileSystemHost, VolumeParams};
use winfsp::U16CStr;
use winfsp_sys::FILE_ACCESS_RIGHTS;

struct Probe;

impl FileSystemContext for Probe {
    type FileContext = ();

    fn get_security_by_name(
        &self,
        _file_name: &U16CStr,
        _security_descriptor: Option<&mut [c_void]>,
        _reparse_point_resolver: impl FnOnce(&U16CStr) -> Option<FileSecurity>,
    ) -> winfsp::Result<FileSecurity> {
        Ok(FileSecurity {
            reparse: false,
            sz_security_descriptor: 0,
            attributes: 0x10,
        })
    }

    fn open(
        &self,
        _file_name: &U16CStr,
        _create_options: u32,
        _granted_access: FILE_ACCESS_RIGHTS,
        _file_info: &mut OpenFileInfo,
    ) -> winfsp::Result<Self::FileContext> {
        Ok(())
    }

    fn close(&self, _context: Self::FileContext) {}

    fn get_volume_info(
        &self,
        out_volume_info: &mut winfsp::filesystem::VolumeInfo,
    ) -> winfsp::Result<()> {
        out_volume_info.total_size = 5 * 1024 * 1024 * 1024 * 1024;
        out_volume_info.free_size = 4 * 1024 * 1024 * 1024 * 1024;
        out_volume_info.set_volume_label("CloudLensProbe");
        Ok(())
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    println!("init");
    let _init = winfsp::winfsp_init()?;
    let mut params = VolumeParams::default();
    params
        .filesystem_name("Probe")
        .sector_size(512)
        .sectors_per_allocation_unit(1)
        .max_component_length(255);
    println!("new host");
    let mut host = FileSystemHost::<Probe>::new(params, Probe)?;
    println!("mount");
    host.mount("X:")?;
    println!("start");
    host.start()?;
    println!("mounted X: for 15 seconds");
    std::thread::sleep(Duration::from_secs(15));
    host.stop();
    host.unmount();
    println!("stopped");
    Ok(())
}
