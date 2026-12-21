enum MobileStartupFailure {
  readError,
  pageLeft,
  decoderOrNoFrame,
  noDolbyMetadata,
  notPresented,
  surfaceUnavailable,
  containerInvalid,
  audioFailed,
  outputChainUnavailable,
}

bool softwareMayHelp(MobileStartupFailure failure) =>
    failure == MobileStartupFailure.decoderOrNoFrame ||
    failure == MobileStartupFailure.noDolbyMetadata;

typedef MobileStartupIssue = ({MobileStartupFailure kind, String message});
