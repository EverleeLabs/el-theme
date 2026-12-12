<?php
/**
 * Stubs for the Beaver Builder and Beaver Themer classes the theme calls, so
 * PHPStan knows their signatures.  Only read by PHPStan - never loaded by
 * WordPress, and left out of the release zip.
 *
 * @package el-theme
 */

// phpcs:disable

class FLBuilderModel {
    /**
     * @param int|null $post_id
     */
    public static function is_builder_enabled( $post_id = null ): bool {}

    public static function is_builder_active(): bool {}

    /** @param bool $cached */
    public static function get_global_settings( $cached = true ): stdClass {}
}

class FLThemeBuilderLayoutData {
    /** @return int[] */
    public static function get_current_page_header_ids(): array {}

    /** @return int[] */
    public static function get_current_page_footer_ids(): array {}
}

class FLThemeBuilderLayoutRenderer {
    public static function render_header(): void {}

    public static function render_footer(): void {}

    public static function render_content_layout(): void {}
}
