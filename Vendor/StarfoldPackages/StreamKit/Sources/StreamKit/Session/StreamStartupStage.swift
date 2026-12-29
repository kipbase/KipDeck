//
//  StreamStartupStage.swift
//  StreamKit
//

/// Fine-grained startup milestones emitted while a stream is being established.
/// Stages are always reported in the order declared below.
public enum StreamStartupStage: String, Sendable, Equatable, CaseIterable {
    case preparingConnection
    case requestingSession
    case exchangingSDP
    case collectingCandidates
    case exchangingICE
    case connectingICE
    case waitingForMedia
    case waitingForFirstFrame
}