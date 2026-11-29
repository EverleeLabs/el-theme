<?php
/**
 * Site code: custom code output in the <head>, after <body> opens, and
 * before </body>.
 *
 * Edited at Appearance > Site Code. The code is printed exactly as entered,
 * so only users who can both manage options and post unfiltered HTML can see
 * the screen or save it (administrators on single sites, super admins on
 * multisite; nobody when DISALLOW_UNFILTERED_HTML is set).
 *
 * Stored in an option rather than a theme mod so it survives switching to a
 * child theme.
 *
 * @package EL_Theme
 */

if ( ! defined( 'ABSPATH' ) ) {
    exit;
}

define( 'EL_THEME_SITE_CODE_OPTION', 'el_theme_site_code' );

/**
 * The locations code can be added to.
 *
 * @return array Location key => label and description.
 */
function el_theme_site_code_locations() {
    return array(
        'head'   => array(
            'label'       => __( 'Head', 'el-theme' ),
            'description' => __( 'Printed inside <head>, after the theme stylesheets. Use for meta tags, analytics and tag manager scripts, and CSS overrides.', 'el-theme' ),
        ),
        'body'   => array(
            'label'       => __( 'Body', 'el-theme' ),
            'description' => __( 'Printed right after the opening <body> tag. Use for tag manager <noscript> fallbacks.', 'el-theme' ),
        ),
        'footer' => array(
            'label'       => __( 'Footer', 'el-theme' ),
            'description' => __( 'Printed before the closing </body> tag, after footer scripts. Use for chat widgets and scripts that should load last.', 'el-theme' ),
        ),
    );
}

/**
 * Get the saved code for a location.
 *
 * @param string $location head, body or footer.
 * @return string
 */
function el_theme_get_site_code( $location ) {
    $code = get_option( EL_THEME_SITE_CODE_OPTION, array() );

    return ( is_array( $code ) && isset( $code[ $location ] ) ) ? (string) $code[ $location ] : '';
}

/**
 * Whether the current user may view and save site code.
 *
 * @return bool
 */
function el_theme_user_can_edit_site_code() {
    return current_user_can( 'manage_options' ) && current_user_can( 'unfiltered_html' );
}

/* Front end
--------------------------------------------- */

add_action( 'wp_head', 'el_theme_print_head_code', 10 );
add_action( 'wp_body_open', 'el_theme_print_body_code', 1 );
add_action( 'wp_footer', 'el_theme_print_footer_code', 100 );

function el_theme_print_head_code() {
    el_theme_print_site_code( 'head' );
}

function el_theme_print_body_code() {
    el_theme_print_site_code( 'body' );
}

function el_theme_print_footer_code() {
    el_theme_print_site_code( 'footer' );
}

/**
 * Print the saved code for a location.
 *
 * Skipped while the Beaver Builder editor is open, so analytics don't record
 * editing sessions and a broken snippet can't break the editor.
 *
 * @param string $location head, body or footer.
 */
function el_theme_print_site_code( $location ) {
    if ( class_exists( 'FLBuilderModel' ) && FLBuilderModel::is_builder_active() ) {
        return;
    }

    $code = el_theme_get_site_code( $location );

    if ( '' === trim( $code ) ) {
        return;
    }

    // Printed unescaped on purpose: only users with unfiltered_html can save it.
    echo "\n" . $code . "\n"; // phpcs:ignore WordPress.Security.EscapeOutput.OutputNotEscaped
}

/* Settings screen
--------------------------------------------- */

add_action( 'admin_init', 'el_theme_register_site_code_setting' );

function el_theme_register_site_code_setting() {
    register_setting(
        'el_theme_site_code',
        EL_THEME_SITE_CODE_OPTION,
        array(
            'type'              => 'array',
            'sanitize_callback' => 'el_theme_sanitize_site_code',
            'default'           => array(),
            'show_in_rest'      => false,
        )
    );
}

/**
 * Keep only known locations, and refuse changes from users without
 * unfiltered_html (options.php only checks manage_options).
 *
 * @param mixed $input Submitted value.
 * @return array
 */
function el_theme_sanitize_site_code( $input ) {
    $saved = get_option( EL_THEME_SITE_CODE_OPTION, array() );

    if ( ! el_theme_user_can_edit_site_code() ) {
        return is_array( $saved ) ? $saved : array();
    }

    $clean = array();

    foreach ( array_keys( el_theme_site_code_locations() ) as $location ) {
        $clean[ $location ] = ( is_array( $input ) && isset( $input[ $location ] ) ) ? (string) $input[ $location ] : '';
    }

    return $clean;
}

add_action( 'admin_menu', 'el_theme_add_site_code_page' );

function el_theme_add_site_code_page() {
    if ( ! el_theme_user_can_edit_site_code() ) {
        return;
    }

    $hook = add_theme_page(
        __( 'Site Code', 'el-theme' ),
        __( 'Site Code', 'el-theme' ),
        'manage_options',
        'el-theme-site-code',
        'el_theme_render_site_code_page'
    );

    add_action(
        'admin_enqueue_scripts',
        function ( $hook_suffix ) use ( $hook ) {
            if ( $hook_suffix === $hook ) {
                el_theme_enqueue_site_code_editor();
            }
        }
    );
}

/**
 * Syntax highlighting for the code fields, unless the user has turned it off
 * in their profile.
 */
function el_theme_enqueue_site_code_editor() {
    $settings = wp_enqueue_code_editor( array( 'type' => 'text/html' ) );

    if ( false === $settings ) {
        return;
    }

    wp_add_inline_script(
        'code-editor',
        sprintf(
            'jQuery( function() { document.querySelectorAll( ".el-site-code-field" ).forEach( function( field ) { wp.codeEditor.initialize( field, %s ); } ); } );',
            wp_json_encode( $settings )
        )
    );

    wp_add_inline_style( 'code-editor', '.el-site-code-form .CodeMirror { height: 220px; border: 1px solid #c3c4c7; }' );
}

function el_theme_render_site_code_page() {
    if ( ! el_theme_user_can_edit_site_code() ) {
        return;
    }
    ?>
    <div class="wrap">
        <h1><?php echo esc_html( get_admin_page_title() ); ?></h1>

        <p><?php esc_html_e( 'Add code to every page on the front end of the site. It is printed exactly as entered, so check it carefully: broken markup or scripts can break the site. Code is not output while the Beaver Builder editor is open.', 'el-theme' ); ?></p>

        <form class="el-site-code-form" method="post" action="options.php">
            <?php settings_fields( 'el_theme_site_code' ); ?>

            <table class="form-table" role="presentation">
                <?php foreach ( el_theme_site_code_locations() as $location => $field ) : ?>
                    <?php $id = 'el-site-code-' . $location; ?>
                    <tr>
                        <th scope="row">
                            <label for="<?php echo esc_attr( $id ); ?>"><?php echo esc_html( $field['label'] ); ?></label>
                        </th>
                        <td>
                            <textarea
                                id="<?php echo esc_attr( $id ); ?>"
                                class="el-site-code-field large-text code"
                                name="<?php echo esc_attr( EL_THEME_SITE_CODE_OPTION . '[' . $location . ']' ); ?>"
                                rows="10"
                                aria-describedby="<?php echo esc_attr( $id . '-description' ); ?>"
                            ><?php echo esc_textarea( el_theme_get_site_code( $location ) ); ?></textarea>
                            <p class="description" id="<?php echo esc_attr( $id . '-description' ); ?>"><?php echo esc_html( $field['description'] ); ?></p>
                        </td>
                    </tr>
                <?php endforeach; ?>
            </table>

            <?php submit_button(); ?>
        </form>
    </div>
    <?php
}
