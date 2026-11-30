package com.homeflix.acquisition.downloads;

import java.util.List;
import java.util.UUID;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import com.homeflix.acquisition.catalogue.DownloadableEntry;
import com.homeflix.acquisition.catalogue.EntryRepository;
import com.homeflix.acquisition.library.LibraryClient;
import com.homeflix.acquisition.torrent.QbittorrentClient;
import com.homeflix.acquisition.web.NotFoundException;
import com.homeflix.acquisition.web.RejectedRequestException;

/**
 * Starts and cancels downloads of verified catalogue entries (ACQ-03, ACQ-05, ACQ-09), in the order the
 * consistency rules set (docs/architecture/consistency-rules.md, "Acquisition handoff"):
 *
 * <ul>
 * <li><b>Start:</b> no active job for the entry, then the library is told (it shows the title as
 * downloading), then the job is created QUEUED with the entry's info hash and the torrent added. If the
 * library does not answer, nothing is created anywhere. If adding the torrent fails in any way, the torrent
 * is removed in case the client accepted it, the job is FAILED and the library is told.</li>
 * <li><b>Cancel:</b> the torrent and its partial data are removed from the client, the job becomes FAILED
 * with {@code cancelled}, and the library is told. If the library cannot be told, the job stays marked as
 * not synced, and the next status check tells it ({@link DownloadTracker}).</li>
 * </ul>
 *
 * <p>A cancel can arrive while a start is adding the torrent. The cancel holds the job's lock while it
 * removes the torrent, and the start checks the job under the same lock once the torrent is added: if the
 * job was cancelled meanwhile, the start removes the torrent itself. Either way no torrent is left running
 * for a finished job.
 *
 * <p>Every job of an entry has the same info hash. A cancelled start can therefore be followed by a new
 * start of the same entry before its own cleanup runs. That cleanup removes the torrent only if no other job
 * of the entry is active, under the entry's lock, which a start also takes to create its job: a late cleanup
 * never removes the torrent and the files of the start that followed.
 *
 * <p>The library is told about a failure under the same lock, and not at all if the entry has a newer job: it
 * then follows that job. A start holds the lock while it tells the library, so a late failure notice of an
 * earlier attempt can no longer make the entry UNAVAILABLE after a new attempt told it the title downloads.
 *
 * <p>A crash between the job's creation and the torrent's addition leaves a QUEUED job whose torrent is not
 * in the client. The status check fails it with {@code torrent_missing} after a grace period.
 *
 * The caller's permission is checked before the controller is called ({@code @AdminOnly}).
 */
@Service
public class DownloadService {

	static final String CANCELLED = "cancelled";
	static final String CLIENT_ERROR = "client_error";

	private static final Logger log = LoggerFactory.getLogger(DownloadService.class);

	private final EntryRepository entries;
	private final DownloadRepository downloads;
	private final LibraryClient library;
	private final QbittorrentClient torrents;
	private final TransactionTemplate transaction;

	DownloadService(EntryRepository entries, DownloadRepository downloads, LibraryClient library,
			QbittorrentClient torrents, PlatformTransactionManager transactionManager) {
		this.entries = entries;
		this.downloads = downloads;
		this.library = library;
		this.torrents = torrents;
		this.transaction = new TransactionTemplate(transactionManager);
	}

	public Download start(UUID entryId, UUID startedBy) {
		DownloadableEntry entry = entries.findDownloadable(entryId).orElseThrow(NotFoundException::new);
		UUID jobId;
		try {
			// Under the entry's lock, held while the library is told: a late cleanup or failure notice of an
			// earlier attempt either comes first, or sees this job and leaves it alone (see below).
			jobId = transaction.execute(status -> {
				downloads.lockEntry(entry.id());
				if (downloads.hasActiveJob(entryId)) {
					throw inProgress();
				}
				// The library first, so the catalogue never misses a download that is running.
				library.downloadStarting(entry.id(), entry.title());
				return downloads.insertQueued(entry.id(), entry.infoHash(), startedBy);
			});
		}
		catch (DuplicateKeyException ex) {
			// An active job already has this torrent. The library call changed nothing (idempotent).
			throw inProgress();
		}

		try {
			torrents.add(entry.downloadSource(), entry.infoHash(), "homeflix-job-" + jobId);
		}
		catch (RuntimeException ex) {
			failStart(jobId, entry, ex);
			throw ex;
		}
		removeTorrentIfCancelledMeanwhile(jobId, entry.id());
		log.info("Download {} of entry {} started by account {}", jobId, entry.id(), startedBy);
		return get(jobId);
	}

	public Download cancel(UUID jobId) {
		UUID entryId = transaction.execute(status -> {
			DownloadRepository.Job job = downloads.lock(jobId).orElseThrow(NotFoundException::new);
			// A verified file is being handed to the library: removing it now could take a file away from the
			// library after it was linked.
			if (!job.state().active() || job.completedRelativePath() != null) {
				throw new RejectedRequestException(HttpStatus.CONFLICT, "download_not_cancellable",
						"This download has already finished and cannot be cancelled.");
			}
			// Under the job's lock, so a start that is adding this torrent sees the cancel once it is done.
			// If the client is down, this throws and the job stays as it was.
			torrents.delete(job.clientHash());
			downloads.markFailed(jobId, CANCELLED);
			return job.entryId();
		});
		log.info("Download {} cancelled", jobId);
		tellLibraryItFailed(jobId, entryId);
		return get(jobId);
	}

	/**
	 * Removes a finished download from the history. Only the record goes: the library keeps its title, and a file
	 * or torrent left by a failure is not touched. An active download is cancelled first, never deleted. A failure that
	 * keeps its torrent and file for a new start (handoff_failed, file_unreadable) is refused too: deleting its job
	 * would leave the torrent in the client for good, since the torrents are found through their jobs.
	 */
	public void delete(UUID jobId) {
		transaction.executeWithoutResult(status -> {
			// Under the job's lock, so a cancel or a status update cannot cross the delete.
			downloads.lock(jobId).orElseThrow(NotFoundException::new);
			if (!downloads.deleteFinished(jobId)) {
				String code = downloads.find(jobId).map(Download::errorCode).orElse(null);
				boolean kept = FailureMessages.HANDOFF_FAILED.equals(code) || FailureMessages.FILE_UNREADABLE.equals(code);
				throw new RejectedRequestException(HttpStatus.CONFLICT, "download_not_deletable", kept
						? "This download cannot be deleted: its file is kept so that you can start it again."
						: "This download cannot be deleted yet. Cancel it if it is still running, or try again in a moment.");
			}
		});
		log.info("Download {} deleted from the history", jobId);
	}

	/** Every download, newest first, for the download screen (ACQ-04). */
	public List<Download> list() {
		return downloads.findAll();
	}

	public Download get(UUID jobId) {
		return downloads.find(jobId).orElseThrow(NotFoundException::new);
	}

	/**
	 * Adding the torrent failed. The client may still have accepted it (a read timeout after the request
	 * arrived), so it is removed by its info hash before the job is marked FAILED. A failure of this cleanup
	 * is kept with the first error, which is the one the administrator gets.
	 */
	private void failStart(UUID jobId, DownloadableEntry entry, RuntimeException cause) {
		try {
			removeTorrentUnlessAnotherJobIsActive(jobId, entry.id(), entry.infoHash());
		}
		catch (RuntimeException ex) {
			cause.addSuppressed(ex);
		}
		try {
			if (downloads.markFailed(jobId, CLIENT_ERROR)) {
				tellLibraryItFailed(jobId, entry.id());
			}
		}
		catch (RuntimeException ex) {
			cause.addSuppressed(ex);
		}
	}

	private void removeTorrentIfCancelledMeanwhile(UUID jobId, UUID entryId) {
		transaction.executeWithoutResult(status -> {
			// The entry's lock first, then the job's: the order a start and a cancel take them in.
			downloads.lockEntry(entryId);
			DownloadRepository.Job job = downloads.lock(jobId).orElseThrow(NotFoundException::new);
			if (job.state().active()) {
				return;
			}
			if (downloads.hasOtherActiveJob(job.clientHash(), jobId)) {
				log.info("Download {} was cancelled while its torrent was added: the torrent is kept for the "
						+ "download of the same title started since", jobId);
				return;
			}
			try {
				torrents.delete(job.clientHash());
				log.info("Download {} was cancelled while its torrent was added: torrent removed", jobId);
			}
			catch (RuntimeException ex) {
				// The job is already cancelled and the library told. The status check removes the torrent.
				log.warn("Download {} was cancelled while its torrent was added, and the torrent could not be "
						+ "removed yet", jobId, ex);
			}
		});
	}

	/** A torrent of another active job of the entry is kept: it has the same info hash (see above). */
	private void removeTorrentUnlessAnotherJobIsActive(UUID jobId, UUID entryId, String hash) {
		transaction.executeWithoutResult(status -> {
			downloads.lockEntry(entryId);
			if (!downloads.hasOtherActiveJob(hash, jobId)) {
				torrents.delete(hash);
			}
		});
	}

	private void tellLibraryItFailed(UUID jobId, UUID entryId) {
		transaction.executeWithoutResult(status -> {
			downloads.lockEntry(entryId);
			if (downloads.hasNewerJob(jobId, entryId)) {
				// A new attempt has told the library since: its own outcome is what the library must show.
				downloads.markLibrarySynced(jobId);
			}
			else if (library.downloadFailed(entryId)) {
				downloads.markLibrarySynced(jobId);
			}
		});
	}

	private static RejectedRequestException inProgress() {
		return new RejectedRequestException(HttpStatus.CONFLICT, "download_in_progress",
				"A download of this title is already in progress.");
	}

}
