/* OCFS: SFTP through Entware's sftp-server, which OpenCreator installs (opkg
 * openssh-sftp-server). The root file system is read-only and has no sftp-server of its own,
 * so dropbear looks for it where Entware puts it; OpenCreator's 06-sftp.sh then has nothing
 * to patch. */
#define SFTPSERVER_PATH "/opt/libexec/sftp-server"
