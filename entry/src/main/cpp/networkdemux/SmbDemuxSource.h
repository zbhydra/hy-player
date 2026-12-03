#ifndef HYPLAYER_SMB_DEMUX_SOURCE_H
#define HYPLAYER_SMB_DEMUX_SOURCE_H

#include "NetworkDemuxer.h"
#include "../smb/SmbTransport.h"

namespace hyplayer::networkdemux {
int OpenSmbDemuxer(const smb::Endpoint &endpoint, smb::Credentials &credentials, const std::string &path,
                   std::shared_ptr<ReadCancellation> cancellation, std::unique_ptr<NetworkDemuxer> &result);
}

#endif
