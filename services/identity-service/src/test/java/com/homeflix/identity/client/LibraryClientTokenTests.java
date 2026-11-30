package com.homeflix.identity.client;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.time.Duration;

import org.junit.jupiter.api.Test;

/** The identity service refuses to start with a missing or short secret for the library (ADR-0022). */
class LibraryClientTokenTests {

	private static LibraryClient clientWith(String token) {
		return new LibraryClient("http://library-service:8082", token, Duration.ofSeconds(2), Duration.ofSeconds(5));
	}

	@Test
	void aSecretOfAtLeast32CharactersIsAccepted() {
		assertThatCode(() -> clientWith("a".repeat(32))).doesNotThrowAnyException();
	}

	@Test
	void aShortSecretIsRefused() {
		assertThatThrownBy(() -> clientWith("a".repeat(31)))
				.isInstanceOf(IllegalStateException.class)
				.hasMessageContaining("IDENTITY_TO_LIBRARY_TOKEN must be at least 32 characters long.");
	}

	@Test
	void aMissingSecretIsRefused() {
		assertThatThrownBy(() -> clientWith("")).isInstanceOf(IllegalStateException.class);
	}

}
