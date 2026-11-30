package com.homeflix.library.security;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import org.junit.jupiter.api.Test;

/** The library refuses to start with a missing, short or shared service secret (ADR-0022). */
class ServiceTokenGuardTests {

	private static final String LONG_A = "a".repeat(32);
	private static final String LONG_B = "b".repeat(32);

	@Test
	void twoDifferentSecretsOfAtLeast32CharactersAreAccepted() {
		assertThatCode(() -> new ServiceTokenGuard(LONG_A, LONG_B)).doesNotThrowAnyException();
	}

	@Test
	void aShortAcquisitionSecretIsRefused() {
		assertThatThrownBy(() -> new ServiceTokenGuard("a".repeat(31), LONG_B))
				.isInstanceOf(IllegalStateException.class)
				.hasMessageContaining("ACQUISITION_TO_LIBRARY_TOKEN must be at least 32 characters long.");
	}

	@Test
	void aShortIdentitySecretIsRefused() {
		assertThatThrownBy(() -> new ServiceTokenGuard(LONG_A, "b".repeat(31)))
				.isInstanceOf(IllegalStateException.class)
				.hasMessageContaining("IDENTITY_TO_LIBRARY_TOKEN must be at least 32 characters long.");
	}

	@Test
	void aMissingSecretIsRefused() {
		assertThatThrownBy(() -> new ServiceTokenGuard("", LONG_B)).isInstanceOf(IllegalStateException.class);
		assertThatThrownBy(() -> new ServiceTokenGuard(LONG_A, " ")).isInstanceOf(IllegalStateException.class);
	}

	@Test
	void theTwoSecretsMustDiffer() {
		assertThatThrownBy(() -> new ServiceTokenGuard(LONG_A, LONG_A))
				.isInstanceOf(IllegalStateException.class)
				.hasMessageContaining("must differ");
	}

}
